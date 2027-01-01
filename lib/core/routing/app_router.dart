import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/youtube/youtube_exceptions.dart';
import '../../domain/models/app_settings.dart';
import '../../features/history/history_screen.dart';
import '../../features/home/home_screen.dart';
import '../../features/home/home_see_all_screen.dart';
import '../../features/home/home_section_screen.dart';
import '../../features/library/library_screen.dart';
import '../../features/library/playlist_detail_screen.dart';
import '../../features/liked/liked_screen.dart';
import '../../features/player/now_playing_screen.dart';
import '../../features/player/player_provider.dart';
import '../../features/player/queue_screen.dart';
import '../../features/player/widgets/mini_player.dart';
import '../../features/profile/content_language_screen.dart';
import '../../features/profile/profile_screen.dart';
import '../../features/search/search_screen.dart';
import '../../features/welcome/welcome_screen.dart';
import '../../shared/widgets/floating_nav_bar.dart';
import '../providers/audio_providers.dart';
import '../providers/settings_providers.dart';
import '../providers/storage_providers.dart';
import 'app_routes.dart';

/// Settings read synchronously at start-up so the first route is correct.
final _initialSettingsProvider = Provider<AppSettings>((ref) {
  try {
    return ref.read(settingsRepositoryProvider).read();
  } catch (error) {
    debugPrint('Initial settings unavailable: $error');
    return const AppSettings();
  }
});

/// Router auth state used by [GoRouter.refreshListenable].
///
/// The router is created exactly once for the app's lifetime. Only this small
/// notifier changes when the saved name changes, so the redirect re-evaluates
/// without replacing the router (and therefore without rebuilding the whole
/// navigator while a dialog is animating).
class _RouterRefresh extends ChangeNotifier {
  _RouterRefresh(this._userName);

  String _userName;

  String get userName => _userName;

  bool get hasName => _userName.trim().isNotEmpty;

  void update(String userName) {
    if (userName == _userName) return;
    _userName = userName;
    notifyListeners();
  }
}

/// Application router using a [ShellRoute] for the floating navigation shell.
///
/// The redirect keeps the first-launch name screen exclusive: Home is never
/// built for a user without a saved name.
final appRouterProvider = Provider<GoRouter>((ref) {
  // Keep the router instance for the entire session.
  ref.keepAlive();

  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
  final shellNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'shell');
  final refresh = _RouterRefresh(ref.read(_initialSettingsProvider).userName);

  ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
    final value = next.value;
    if (value == null) return;
    refresh.update(value.userName);
  });

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: AppRoutes.home,
    refreshListenable: refresh,
    redirect: (context, state) {
      final hasName = refresh.hasName;
      final onWelcome = state.matchedLocation == AppRoutes.welcome;

      if (!hasName && !onWelcome) return AppRoutes.welcome;
      if (hasName && onWelcome) return AppRoutes.home;
      return null;
    },
    routes: [
      ShellRoute(
        navigatorKey: shellNavigatorKey,
        builder: (context, state, child) {
          return _AppShell(location: state.uri.path, child: child);
        },
        routes: [
          GoRoute(
            path: AppRoutes.home,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: HomeScreen()),
          ),
          GoRoute(
            path: AppRoutes.search,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: SearchScreen()),
          ),
          GoRoute(
            path: AppRoutes.library,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: LibraryScreen()),
          ),
          GoRoute(
            path: AppRoutes.history,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: HistoryScreen()),
          ),
          GoRoute(
            path: AppRoutes.liked,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: LikedScreen()),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.profile,
        pageBuilder: (context, state) =>
            _slideInPage(state, const ProfileScreen()),
      ),
      GoRoute(
        path: AppRoutes.contentLanguage,
        pageBuilder: (context, state) =>
            _slideInPage(state, const ContentLanguageScreen()),
      ),
      GoRoute(
        path: AppRoutes.nowPlaying,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const NowPlayingScreen(),
          transitionDuration: const Duration(milliseconds: 380),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(opacity: curved, child: child),
            );
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.queue,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const QueueScreen(),
          transitionDuration: const Duration(milliseconds: 320),
          reverseTransitionDuration: const Duration(milliseconds: 260),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(opacity: curved, child: child),
            );
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.playlistDetailPattern,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: PlaylistDetailScreen(
            playlistId: state.pathParameters['id'] ?? '',
          ),
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.12, 0),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(opacity: curved, child: child),
            );
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.homeSectionPattern,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: HomeSectionScreen(
            sectionKey: state.pathParameters['section'] ?? '',
          ),
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.12, 0),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(opacity: curved, child: child),
            );
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.homeSeeAllPattern,
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: HomeSeeAllScreen(
            shelfKey: state.pathParameters['shelf'] ?? '',
          ),
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.12, 0),
                end: Offset.zero,
              ).animate(curved),
              child: FadeTransition(opacity: curved, child: child),
            );
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.welcome,
        pageBuilder: (context, state) =>
            const NoTransitionPage(child: WelcomeScreen()),
      ),
    ],
  );

  ref.onDispose(() {
    router.dispose();
    refresh.dispose();
  });
  return router;
});

Page<void> _slideInPage(GoRouterState state, Widget child) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.12, 0),
          end: Offset.zero,
        ).animate(curved),
        child: FadeTransition(opacity: curved, child: child),
      );
    },
  );
}

class _AppShell extends ConsumerWidget {
  const _AppShell({required this.location, required this.child});

  final String location;
  final Widget child;

  int get _currentIndex {
    final index = AppRoutes.tabRoutes.indexWhere(location.startsWith);
    return index < 0 ? 0 : index;
  }

  bool get _isHomeTab => location == AppRoutes.home;

  bool get _isSearchTab => location == AppRoutes.search;

  /// Clears focus from an editable field (the Search box) so the first back
  /// press dismisses the keyboard and the next one can leave the tab.
  bool _unfocusEditableField() {
    final focus = FocusManager.instance.primaryFocus;
    final focusContext = focus?.context;
    if (focus == null || focusContext == null) return false;

    final isEditable =
        focusContext.findAncestorStateOfType<EditableTextState>() != null;
    if (!isEditable) return false;

    focus.unfocus();
    return true;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(audioPlaybackErrorProvider, (previous, next) {
      final error = next.value;
      if (error is! RateLimitedException) return;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                error.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );
      });
    });

    ref.listen(audioNoticeProvider, (previous, next) {
      final notice = next.value;
      if (notice == null) return;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                notice.message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              action: notice.message == 'No connection'
                  ? SnackBarAction(
                      label: 'Retry',
                      onPressed: () {
                        unawaited(ref.read(playerProvider.notifier).next());
                      },
                    )
                  : null,
            ),
          );
      });
    });

    final canPop = _isHomeTab;

    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        // On Search, back dismisses the keyboard/focus first. Pushed routes,
        // dialogs and sheets sit above the shell and handle their own back
        // before this callback is reached.
        if (_isSearchTab && _unfocusEditableField()) return;
        if (!canPop) context.go(AppRoutes.home);
      },
      child: Scaffold(
        body: Column(
          children: [
            // Tab content is laid out above the mini player and nav so lists
            // never scroll underneath them.
            Expanded(child: child),
            const MiniPlayer(),
            FloatingNavBar(
              currentIndex: _currentIndex,
              onTap: (index) {
                context.go(AppRoutes.tabRoutes[index]);
              },
            ),
          ],
        ),
      ),
    );
  }
}
