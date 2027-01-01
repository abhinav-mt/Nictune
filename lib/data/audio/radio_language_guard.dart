import 'package:flutter/foundation.dart';

import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import '../youtube/radio_grouping.dart';

/// Why a candidate was rejected by the strict radio language guard.
enum RadioGuardDropReason {
  otherScript('other-language script'),
  otherKeyword('other-language keyword'),
  otherChannel('channel allowlist'),
  otherLearnedChannel('learned other-language channel'),
  noSignal('no-signal dropped');

  const RadioGuardDropReason(this.label);

  final String label;
}

/// Why a kept candidate passed the strict radio language guard.
enum RadioGuardKeepReason {
  scriptMatch('script match'),
  keyword('keyword'),
  allowlist('allowlist'),
  learnedChannel('learned channel'),
  sameGroup('same album'),
  noSignalTopN('no-signal top-N'),
  relaxed('relaxed');

  const RadioGuardKeepReason(this.label);

  final String label;
}

/// One rejected candidate and the reason it failed the guard.
@immutable
class RadioGuardDrop {
  const RadioGuardDrop({
    required this.song,
    required this.rank,
    required this.reason,
  });

  final Song song;

  /// Zero-based position in the source list returned by YouTube.
  final int rank;

  final RadioGuardDropReason reason;
}

/// One kept candidate with the reason it passed.
@immutable
class RadioGuardKeep {
  const RadioGuardKeep({
    required this.song,
    required this.rank,
    required this.reason,
  });

  final Song song;

  /// Zero-based original source rank.
  final int rank;

  final RadioGuardKeepReason reason;
}

/// Diagnostics and surviving candidates from one strict guard pass.
@immutable
class RadioLanguageGuardResult {
  const RadioLanguageGuardResult({
    required this.language,
    required this.kept,
    required this.dropped,
    required this.rawCount,
    required this.consideredCount,
    required this.relaxedCount,
    required this.otherScriptDropped,
    required this.otherKeywordDropped,
    required this.otherChannelDropped,
    required this.noSignalDropped,
    this.keptDetails = const [],
    this.otherLearnedChannelDropped = 0,
  });

  final ContentLanguage language;

  /// Candidates that passed the guard, preserving source order.
  final List<Song> kept;

  /// Kept candidates with their original rank and keep reason.
  final List<RadioGuardKeep> keptDetails;

  /// Candidates rejected after relaxation (never includes relaxed items).
  final List<RadioGuardDrop> dropped;

  /// Unique candidates supplied by the source (before exclusion/duration).
  final int rawCount;

  /// Unique, eligible candidates evaluated by the guard (queue/played/duration
  /// exclusions removed, original ranks preserved).
  final int consideredCount;

  /// No-signal candidates restored from ranks 6-15 so at least 10 remain.
  final int relaxedCount;

  final int otherScriptDropped;
  final int otherKeywordDropped;
  final int otherChannelDropped;
  final int otherLearnedChannelDropped;
  final int noSignalDropped;

  int get droppedCount => dropped.length;

  /// All candidates that failed strict rules, including relaxed no-signal ones.
  int get strictFailedCount => droppedCount + relaxedCount;

  double get strictFailedRatio =>
      consideredCount == 0 ? 0 : strictFailedCount / consideredCount;

  double get droppedRatio =>
      consideredCount == 0 ? 0 : droppedCount / consideredCount;

  List<String> get droppedTitles => [
    for (final drop in dropped) drop.song.title,
  ];

  Map<String, RadioGuardKeepReason> get keepReasonById => {
    for (final keep in keptDetails) keep.song.id: keep.reason,
  };

  Map<String, int> get sourceRankById => {
    for (final keep in keptDetails) keep.song.id: keep.rank,
  };
}

/// Final right-before-append result.
@immutable
class RadioFinalCheckResult {
  const RadioFinalCheckResult({required this.kept, required this.dropped});

  final List<Song> kept;
  final List<RadioGuardDrop> dropped;
}

/// Strict language guard for autoplay radio candidates.
///
/// A candidate passes only with a positive signal for the session's seed
/// language (script, keyword, channel allowlist, learned channel, tags or
/// description, or the same explicitly-named movie/album as a kept candidate).
/// Candidates that positively match another language are always dropped.
/// No-signal candidates are kept only from the top 5 original ranks, only on
/// channels that are not learned as another language and only when their
/// description/tags do not mention another language. Multi-language channels
/// need a positive title/description/tags signal. Relaxation (<10 kept) only
/// restores plain no-signal candidates from ranks 6-15, never other-language
/// items, ambiguous channels or channels learned as another language.
class RadioLanguageGuard {
  RadioLanguageGuard._();

  /// 1-based top 5 of YouTube's seed list (indices 0-4).
  static const int topNoSignalLimit = 5;

  /// 1-based top 15 used when relaxing so at least [minKept] remain.
  static const int relaxedNoSignalLimit = 15;

  /// Never relax below this many candidates unless positives are unavailable.
  static const int minKept = 10;

  static RadioLanguageGuardResult apply(
    List<Song> candidates,
    ContentLanguage language, {
    Set<String> excludedIds = const {},
    Duration? maxDuration,
    String batchLabel = '',
    bool log = true,
    ChannelLanguageLookup? channelLanguages,
  }) {
    final decisions = <_GuardDecision>[];
    final seenIds = <String>{};
    var rawCount = 0;

    for (var rank = 0; rank < candidates.length; rank++) {
      final song = candidates[rank];
      if (!seenIds.add(song.id)) continue;
      rawCount++;
      if (excludedIds.contains(song.id)) continue;
      if (maxDuration != null && song.duration > maxDuration) continue;
      decisions.add(
        _GuardDecision(
          song: song,
          rank: rank,
          outcome: _classify(song, language, channelLanguages),
        ),
      );
    }

    // A song from the exact same named movie/album as a positively matched
    // song may pass even without its own language signal. Ambiguous channels
    // still need a positive title/description/tags signal.
    final ownGroups = <String>{};
    for (final decision in decisions) {
      if (!decision.isPositiveOwn) continue;
      final group = explicitGroupKeyForSong(decision.song);
      if (group != null && group.isNotEmpty) ownGroups.add(group);
    }
    for (final decision in decisions) {
      if (decision.outcome != _SignalOutcome.noSignal) continue;
      final group = explicitGroupKeyForSong(decision.song);
      if (group != null && ownGroups.contains(group)) {
        decision.outcome = _SignalOutcome.sameGroup;
      }
    }

    final keep = List<bool>.filled(decisions.length, false);
    final keepReason = List<RadioGuardKeepReason?>.filled(decisions.length, null);
    var keptCount = 0;
    for (var i = 0; i < decisions.length; i++) {
      final decision = decisions[i];
      final reason = switch (decision.outcome) {
        _SignalOutcome.ownScript => RadioGuardKeepReason.scriptMatch,
        _SignalOutcome.ownKeyword => RadioGuardKeepReason.keyword,
        _SignalOutcome.ownChannel => RadioGuardKeepReason.allowlist,
        _SignalOutcome.learnedChannel => RadioGuardKeepReason.learnedChannel,
        _SignalOutcome.sameGroup => RadioGuardKeepReason.sameGroup,
        _SignalOutcome.noSignal =>
          decision.rank < topNoSignalLimit
              ? RadioGuardKeepReason.noSignalTopN
              : null,
        _SignalOutcome.ambiguousNoSignal ||
        _SignalOutcome.otherScript ||
        _SignalOutcome.otherKeyword ||
        _SignalOutcome.otherChannel ||
        _SignalOutcome.otherLearnedChannel => null,
      };
      if (reason != null) {
        keep[i] = true;
        keepReason[i] = reason;
        keptCount++;
      }
    }

    // Relaxation: only plain no-signal candidates from ranks 6-15, only until
    // at least 10 remain. Positive different-language matches, learned other
    // channels and ambiguous-channel no-signal items stay dropped.
    var relaxedCount = 0;
    if (keptCount < minKept) {
      for (var i = 0; i < decisions.length && keptCount < minKept; i++) {
        if (keep[i]) continue;
        final decision = decisions[i];
        if (decision.outcome != _SignalOutcome.noSignal) continue;
        if (decision.rank >= relaxedNoSignalLimit) continue;
        keep[i] = true;
        keepReason[i] = RadioGuardKeepReason.relaxed;
        keptCount++;
        relaxedCount++;
      }
    }

    final kept = <Song>[];
    final keptDetails = <RadioGuardKeep>[];
    final dropped = <RadioGuardDrop>[];
    var otherScript = 0;
    var otherKeyword = 0;
    var otherChannel = 0;
    var otherLearnedChannel = 0;
    var noSignal = 0;

    for (var i = 0; i < decisions.length; i++) {
      final decision = decisions[i];
      if (keep[i]) {
        kept.add(decision.song);
        keptDetails.add(
          RadioGuardKeep(
            song: decision.song,
            rank: decision.rank,
            reason: keepReason[i]!,
          ),
        );
        continue;
      }
      final reason = switch (decision.outcome) {
        _SignalOutcome.otherScript => RadioGuardDropReason.otherScript,
        _SignalOutcome.otherKeyword => RadioGuardDropReason.otherKeyword,
        _SignalOutcome.otherChannel => RadioGuardDropReason.otherChannel,
        _SignalOutcome.otherLearnedChannel =>
          RadioGuardDropReason.otherLearnedChannel,
        _ => RadioGuardDropReason.noSignal,
      };
      switch (reason) {
        case RadioGuardDropReason.otherScript:
          otherScript++;
        case RadioGuardDropReason.otherKeyword:
          otherKeyword++;
        case RadioGuardDropReason.otherChannel:
          otherChannel++;
        case RadioGuardDropReason.otherLearnedChannel:
          otherLearnedChannel++;
        case RadioGuardDropReason.noSignal:
          noSignal++;
      }
      dropped.add(
        RadioGuardDrop(
          song: decision.song,
          rank: decision.rank,
          reason: reason,
        ),
      );
    }

    final result = RadioLanguageGuardResult(
      language: language,
      kept: List<Song>.unmodifiable(kept),
      keptDetails: List<RadioGuardKeep>.unmodifiable(keptDetails),
      dropped: List<RadioGuardDrop>.unmodifiable(dropped),
      rawCount: rawCount,
      consideredCount: decisions.length,
      relaxedCount: relaxedCount,
      otherScriptDropped: otherScript,
      otherKeywordDropped: otherKeyword,
      otherChannelDropped: otherChannel,
      otherLearnedChannelDropped: otherLearnedChannel,
      noSignalDropped: noSignal,
    );

    if (log) _log(result, batchLabel);
    return result;
  }

  /// Right-before-append check: drops every song that positively matches a
  /// language other than [language]. This runs on every radio append path.
  static RadioFinalCheckResult finalCheck(
    List<Song> songs,
    ContentLanguage language, {
    ChannelLanguageLookup? channelLanguages,
    String batchLabel = '',
    bool log = true,
  }) {
    final kept = <Song>[];
    final dropped = <RadioGuardDrop>[];
    for (var i = 0; i < songs.length; i++) {
      final song = songs[i];
      final reason = _positiveOtherLanguageReason(
        song,
        language,
        channelLanguages,
      );
      if (reason == null) {
        kept.add(song);
      } else {
        dropped.add(
          RadioGuardDrop(song: song, rank: i, reason: reason),
        );
      }
    }
    final result = RadioFinalCheckResult(
      kept: List<Song>.unmodifiable(kept),
      dropped: List<RadioGuardDrop>.unmodifiable(dropped),
    );
    if (log && kDebugMode) {
      if (dropped.isEmpty) {
        debugPrint(
          '[RadioLanguageGuard] finalCheck batch=$batchLabel '
          'seedLanguage=${language.displayName} kept=${kept.length} '
          'dropped=0',
        );
      } else {
        final titles = dropped
            .map(
              (drop) =>
                  '${drop.song.title} [${drop.song.id}] (${drop.reason.label})',
            )
            .join(' | ');
        debugPrint(
          '[RadioLanguageGuard] finalCheck batch=$batchLabel '
          'seedLanguage=${language.displayName} kept=${kept.length} '
          'dropped=${dropped.length} titles=$titles',
        );
      }
    }
    return result;
  }

  static RadioGuardDropReason? _positiveOtherLanguageReason(
    Song song,
    ContentLanguage language,
    ChannelLanguageLookup? channelLanguages,
  ) {
    final channel = song.artist;
    final learned = channelLanguages?.learnedLanguageForChannel(channel);
    if (learned != null && learned != language) {
      return RadioGuardDropReason.otherLearnedChannel;
    }
    // Ambiguous multi-language labels are neutral; only title/description/tags
    // (or learned counts) may classify a song on them.
    if (!isAmbiguousMultiLanguageChannel(channel) &&
        channelMatchesOtherLanguage(channel, language)) {
      return RadioGuardDropReason.otherChannel;
    }
    final titleArtist = '${song.title} $channel';
    final extra = [...song.tags, song.description].join(' ');
    final fullText = '$titleArtist $extra';
    if (hasOtherLanguageKeyword(fullText, language)) {
      return RadioGuardDropReason.otherKeyword;
    }
    // Another script positively identifies another language on its own.
    if (hasOtherLanguageScript(fullText, language)) {
      return RadioGuardDropReason.otherScript;
    }
    return null;
  }

  static void logSkipped(String reason, {String batchLabel = ''}) {
    if (!kDebugMode) return;
    final batch = batchLabel.isEmpty ? '' : ' batch=$batchLabel';
    debugPrint('[RadioLanguageGuard] skipped reason=$reason$batch');
  }

  static _SignalOutcome _classify(
    Song song,
    ContentLanguage language,
    ChannelLanguageLookup? channelLanguages,
  ) {
    final channel = song.artist;
    final title = song.title;
    final extra = <String>[
      ...song.tags,
      if (song.description.trim().isNotEmpty) song.description,
    ].join(' ').trim();
    final titleArtist = '$title $channel'.trim();
    final titleExtra = '$title $extra'.trim();

    final learned = channelLanguages?.learnedLanguageForChannel(channel);
    if (learned != null && learned != language) {
      return _SignalOutcome.otherLearnedChannel;
    }
    final ambiguous = isAmbiguousMultiLanguageChannel(channel);

    // A channel allowlisted for another language (and not shared with this
    // one) vetoes the candidate even if the title carries weak own signals.
    // Ambiguous multi-language labels stay neutral and are handled below.
    if (!ambiguous && channelMatchesOtherLanguage(channel, language)) {
      return _SignalOutcome.otherChannel;
    }
    if (hasOtherLanguageKeyword(titleArtist, language)) {
      return _SignalOutcome.otherKeyword;
    }
    if (hasLanguageScript(titleArtist, language)) {
      return _SignalOutcome.ownScript;
    }
    if (hasOtherLanguageScript(titleArtist, language)) {
      return _SignalOutcome.otherScript;
    }

    // Tags/description can positively identify the seed language, but also
    // count as positive other-language evidence when they name another one.
    if (extra.isNotEmpty) {
      if (hasOtherLanguageKeyword(extra, language)) {
        return _SignalOutcome.otherKeyword;
      }
      if (hasOtherLanguageScript(extra, language)) {
        return _SignalOutcome.otherScript;
      }
      if (hasLanguageScript(extra, language)) {
        return _SignalOutcome.ownScript;
      }
      if (hasLanguageKeyword(extra, language)) {
        return _SignalOutcome.ownKeyword;
      }
    }

    // Positive title keyword/script always satisfies an ambiguous channel.
    if (hasLanguageKeyword(title, language)) {
      return _SignalOutcome.ownKeyword;
    }
    if (ambiguous) {
      if (hasLanguageScript(titleExtra, language)) {
        return _SignalOutcome.ownScript;
      }
      if (hasLanguageKeyword(titleExtra, language)) {
        return _SignalOutcome.ownKeyword;
      }
    }

    if (learned == language) {
      return _SignalOutcome.learnedChannel;
    }
    if (ambiguous) {
      // Multi-language channel without a positive title/description/tags
      // signal never passes, not even as a top-5 no-signal candidate.
      return _SignalOutcome.ambiguousNoSignal;
    }

    // Non-ambiguous channels can carry the language name themselves.
    if (hasLanguageKeyword(channel, language)) {
      return _SignalOutcome.ownKeyword;
    }
    if (channelMatchesLanguage(channel, language)) {
      return _SignalOutcome.ownChannel;
    }
    return _SignalOutcome.noSignal;
  }

  static void _log(RadioLanguageGuardResult result, String batchLabel) {
    if (!kDebugMode) return;
    final batch = batchLabel.isEmpty ? '' : ' batch=$batchLabel';
    debugPrint(
      '[RadioLanguageGuard] seedLanguage=${result.language.displayName}$batch '
      'considered=${result.consideredCount} kept=${result.kept.length} '
      'dropped=${result.droppedCount} relaxed=${result.relaxedCount} '
      'reasons=(otherScript=${result.otherScriptDropped}, '
      'otherKeyword=${result.otherKeywordDropped}, '
      'otherChannel=${result.otherChannelDropped}, '
      'learnedOther=${result.otherLearnedChannelDropped}, '
      'noSignal=${result.noSignalDropped})',
    );
    if (result.dropped.isNotEmpty) {
      final titles = result.dropped
          .map(
            (drop) =>
                '${drop.song.title} [${drop.song.id}] (${drop.reason.label})',
          )
          .join(' | ');
      debugPrint('[RadioLanguageGuard] dropped titles: $titles');
    }
  }
}

enum _SignalOutcome {
  ownScript,
  ownKeyword,
  ownChannel,
  learnedChannel,
  sameGroup,
  otherScript,
  otherKeyword,
  otherChannel,
  otherLearnedChannel,
  noSignal,
  ambiguousNoSignal,
}

class _GuardDecision {
  _GuardDecision({
    required this.song,
    required this.rank,
    required this.outcome,
  });

  final Song song;
  final int rank;
  _SignalOutcome outcome;

  bool get isPositiveOwn =>
      outcome == _SignalOutcome.ownScript ||
      outcome == _SignalOutcome.ownKeyword ||
      outcome == _SignalOutcome.ownChannel ||
      outcome == _SignalOutcome.learnedChannel;
}
