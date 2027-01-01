import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/youtube/ytmusic_radio_client.dart';
import '../../data/youtube/youtube_service.dart';

/// App-wide YouTube service. UI code should depend on this provider only.
///
/// The client lives for the lifetime of the provider scope and is closed when
/// the scope is disposed.
final youtubeServiceProvider = Provider<YoutubeService>((ref) {
  final service = YoutubeService();
  ref.onDispose(service.dispose);
  return service;
});

/// YouTube Music InnerTube client used for charts and explore pages.
///
/// This is separate from the radio client owned by the audio service so Home
/// data requests never affect playback.
final ytMusicBrowseClientProvider = Provider<YtMusicRadioClient>((ref) {
  final client = YtMusicRadioClient();
  ref.onDispose(client.dispose);
  return client;
});
