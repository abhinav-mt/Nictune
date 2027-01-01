import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/settings_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/content_language.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/gradient_background.dart';
import '../home/home_provider.dart';

/// Full-screen content-language picker opened from Profile.
class ContentLanguageScreen extends ConsumerWidget {
  const ContentLanguageScreen({super.key});

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.profile);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(settingsProvider);
    final selected =
        settings.value?.contentLanguage ?? ContentLanguage.malayalam;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                child: Row(
                  children: [
                    Tooltip(
                      message: 'Back',
                      child: CircularIconButton(
                        key: const ValueKey('content-language-back'),
                        icon: Icons.arrow_back_rounded,
                        onPressed: () => _goBack(context),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Content language',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleLarge,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                      child: Text(
                        'Home shelves and searches use this language.',
                        style: textTheme.bodyMedium,
                      ),
                    ),
                    Material(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(22),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          for (final language in ContentLanguage.values) ...[
                            _LanguageTile(
                              key: ValueKey('language-${language.name}'),
                              language: language,
                              isSelected: selected == language,
                              onTap: () {
                                unawaited(
                                  ref
                                      .read(homeProvider.notifier)
                                      .setLanguage(language),
                                );
                              },
                            ),
                            if (language != ContentLanguage.values.last)
                              Divider(
                                height: 1,
                                thickness: 1,
                                indent: 18,
                                endIndent: 18,
                                color: AppColors.outline.withValues(alpha: 0.5),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageTile extends StatelessWidget {
  const _LanguageTile({
    super.key,
    required this.language,
    required this.isSelected,
    required this.onTap,
  });

  final ContentLanguage language;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      selected: isSelected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  language.displayName,
                  style: textTheme.bodyLarge?.copyWith(
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (isSelected)
                Icon(
                  Icons.check_rounded,
                  key: ValueKey('language-check-${language.name}'),
                  size: 22,
                  color: AppColors.accentLime,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
