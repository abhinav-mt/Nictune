import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/storage_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/app_settings.dart';
import '../../shared/widgets/gradient_background.dart';

/// First-launch screen that captures the name used by the Home greeting.
///
/// The router redirects here whenever the saved name is empty, so returning
/// users never see this screen again.
class WelcomeScreen extends ConsumerStatefulWidget {
  const WelcomeScreen({super.key});

  @override
  ConsumerState<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends ConsumerState<WelcomeScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _controller.text.trim();
    if (name.isEmpty || _saving) return;

    setState(() => _saving = true);

    try {
      await ref.read(settingsRepositoryProvider).setUserName(name);
      // The router listens to settings and moves to Home as soon as the new
      // name is saved, so no second navigation can race the redirect.
    } catch (error) {
      debugPrint('Saving name failed: $error');
      if (!mounted) return;
      setState(() => _saving = false);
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

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 32),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight - 64,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: const BoxDecoration(
                          color: AppColors.accentLime,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.music_note_rounded,
                          size: 34,
                          color: AppColors.onAccent,
                        ),
                      ),
                      const SizedBox(height: 30),
                      Text(
                        'What should we call you?',
                        style: textTheme.displayLarge,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Your name personalises the home screen. '
                        'You can change it later in Profile.',
                        style: textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 32),
                      TextField(
                        key: const ValueKey('welcome-name-field'),
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: true,
                        textCapitalization: TextCapitalization.words,
                        textInputAction: TextInputAction.done,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(
                            AppSettings.maxUserNameLength,
                          ),
                        ],
                        onSubmitted: (_) => _submit(),
                        decoration: const InputDecoration(
                          hintText: 'Your name',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 18,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Up to ${AppSettings.maxUserNameLength} characters',
                        style: textTheme.bodySmall,
                      ),
                      const SizedBox(height: 28),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _controller,
                        builder: (context, value, child) {
                          final canContinue = value.text.trim().isNotEmpty;
                          return SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                              key: const ValueKey('welcome-continue'),
                              onPressed: canContinue && !_saving
                                  ? _submit
                                  : null,
                              child: _saving
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        valueColor: AlwaysStoppedAnimation(
                                          AppColors.onAccent,
                                        ),
                                      ),
                                    )
                                  : const Text('Continue'),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
