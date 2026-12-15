import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/profile/data/user_display_name_repository.dart';
import 'package:moneko/features/profile/presentation/providers/user_profile_provider.dart';
import 'package:moneko/features/profile/presentation/username_l10n.dart';

/// Shared state for the username screens (onboarding and the one-time prompt).
class UsernameFormController {
  const UsernameFormController({
    required this.textController,
    required this.focusNode,
    required this.isSaving,
    required this.error,
    required this.canSubmit,
    required this.submit,
  });

  final TextEditingController textController;
  final FocusNode focusNode;
  final bool isSaving;
  final String? error;
  final bool canSubmit;
  final Future<void> Function() submit;
}

/// Validates locally, then waits for the backend to confirm the save before
/// calling [onSaved]. Failures keep the screen open with an inline error.
UsernameFormController useUsernameForm({
  required BuildContext context,
  required WidgetRef ref,
  required String userId,
  required ValueChanged<String> onSaved,
}) {
  final textController = useTextEditingController();
  final focusNode = useFocusNode();
  final isSaving = useState(false);
  final error = useState<String?>(null);
  useListenable(textController);

  Future<void> submit() async {
    if (isSaving.value) return;
    final l10n = context.l10n;
    final name = textController.text.trim();
    final validationMessage = switch (validateUsername(name)) {
      UsernameValidation.tooShort => l10n.fullNameMinLength(kUsernameMinLength),
      UsernameValidation.tooLong => l10n.nicknameMaxLength(kUsernameMaxLength),
      UsernameValidation.valid => null,
    };
    if (validationMessage != null) {
      error.value = validationMessage;
      HapticFeedback.selectionClick();
      return;
    }

    error.value = null;
    isSaving.value = true;
    try {
      final saved = await ref
          .read(userDisplayNameRepositoryProvider)
          .save(userId: userId, name: name);
      ref.invalidate(userProfileProvider(userId));
      HapticFeedback.lightImpact();
      onSaved(saved);
    } catch (_) {
      if (context.mounted) error.value = l10n.nicknameSaveFailed;
    } finally {
      if (context.mounted) isSaving.value = false;
    }
  }

  return UsernameFormController(
    textController: textController,
    focusNode: focusNode,
    isSaving: isSaving.value,
    error: error.value,
    canSubmit: !isSaving.value && textController.text.trim().isNotEmpty,
    submit: submit,
  );
}

const _kNicknameMascotAsset = 'lib/assets/mascots/moneko-selfie.png';

/// Mascot, title, one-line description and the nickname input.
class UsernameFormFields extends StatelessWidget {
  const UsernameFormFields({
    super.key,
    required this.form,
    required this.fieldColor,
    this.mascotSize = 136,
    this.autofocus = false,
  });

  final UsernameFormController form;
  final Color fieldColor;
  final double mascotSize;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: colorScheme.border),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _NicknameMascot(size: mascotSize),
        const SizedBox(height: 20),
        Text(
          l10n.nicknamePromptTitle,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: colorScheme.foreground,
            letterSpacing: -0.5,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.nicknamePromptDescription,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            color: colorScheme.mutedForeground,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 28),
        TextField(
          controller: form.textController,
          focusNode: form.focusNode,
          autofocus: autofocus,
          enabled: !form.isSaving,
          textInputAction: TextInputAction.done,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          enableSuggestions: false,
          autofillHints: const [AutofillHints.nickname],
          onSubmitted: (_) => form.submit(),
          style: TextStyle(fontSize: 16, color: colorScheme.foreground),
          decoration: InputDecoration(
            hintText: l10n.fullName,
            errorText: form.error,
            errorMaxLines: 2,
            filled: true,
            fillColor: fieldColor,
            border: fieldBorder,
            enabledBorder: fieldBorder,
            focusedBorder: fieldBorder.copyWith(
              borderSide: BorderSide(color: colorScheme.primary, width: 2),
            ),
          ),
        ),
      ],
    );
  }
}

class _NicknameMascot extends StatelessWidget {
  const _NicknameMascot({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      _kNicknameMascotAsset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    );
    if (MediaQuery.disableAnimationsOf(context)) return Center(child: image);
    return Center(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
        builder: (context, value, child) => Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.scale(scale: 0.9 + 0.1 * value, child: child),
        ),
        child: image,
      ),
    );
  }
}
