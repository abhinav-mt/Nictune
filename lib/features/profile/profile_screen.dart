import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/settings_providers.dart';
import '../../core/providers/storage_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/content_language.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/gradient_background.dart';

/// Full-screen profile opened from the Home avatar.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(settingsProvider);
    final selected =
        settings.value?.contentLanguage ?? ContentLanguage.malayalam;
    final userName = settings.value?.userName.trim() ?? '';

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Row(
                  children: [
                    Tooltip(
                      message: 'Back',
                      child: CircularIconButton(
                        key: const ValueKey('profile-back'),
                        icon: Icons.arrow_back_rounded,
                        onPressed: () => _goBack(context),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
                  children: [
                    Text('Profile', style: textTheme.displayLarge),
                    const SizedBox(height: 8),
                    Text('Your Nictune space', style: textTheme.bodyMedium),
                    const SizedBox(height: 22),
                    _NameCard(
                      name: userName,
                      onTap: () => _editName(context, ref, userName),
                    ),
                    const SizedBox(height: 20),
                    _SettingsTile(
                      key: const ValueKey('content-language-row'),
                      icon: Icons.language_rounded,
                      title: 'Content language',
                      subtitle: selected.displayName,
                      onTap: () => context.push(AppRoutes.contentLanguage),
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

  Future<void> _editName(
    BuildContext context,
    WidgetRef ref,
    String currentName,
  ) async {
    // The dialog owns its controller so it is only disposed after the exit
    // animation has fully removed the route. Disposing it here, when
    // showDialog's future completes, is too early and crashes the overlay.
    final name = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black54,
      builder: (dialogContext) => _NameDialog(initialName: currentName),
    );

    if (name == null || name == currentName || !context.mounted) return;

    // Save only after the dialog has closed.
    try {
      await ref.read(settingsRepositoryProvider).setUserName(name);
    } catch (error) {
      debugPrint('Saving profile name failed: $error');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not save your name. Please try again.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }
}

/// Standard settings row with leading icon, title, subtitle and chevron.
class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: [
              Icon(icon, size: 24, color: AppColors.textPrimary),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(
                Icons.chevron_right_rounded,
                size: 24,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Editable name dialog.
///
/// This is a stateful widget so the [TextEditingController] lives exactly as
/// long as the dialog route, including its exit transition.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initialName});

  final String initialName;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      title: const Text('Your name'),
      content: TextField(
        key: const ValueKey('profile-name-field'),
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        inputFormatters: [
          LengthLimitingTextInputFormatter(AppSettings.maxUserNameLength),
        ],
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(hintText: 'What should we call you?'),
      ),
      actions: [
        TextButton(
          key: const ValueKey('profile-name-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, child) {
            return FilledButton(
              key: const ValueKey('profile-name-save'),
              onPressed: value.text.trim().isEmpty ? null : _save,
              child: const Text('Save'),
            );
          },
        ),
      ],
    );
  }
}

class _NameCard extends StatelessWidget {
  const _NameCard({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final displayName = name.isEmpty ? 'Not set' : name;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('profile-name-tile'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Your name', style: textTheme.titleMedium),
                    const SizedBox(height: 4),
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(
                Icons.edit_rounded,
                size: 20,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
