import 'package:flutter/material.dart';

import 'package:moneko/core/core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/shared/widgets/primary_adaptive_button.dart';
import 'package:moneko/shared/widgets/otp_input.dart';

class WhatsAppVerificationModal extends StatefulWidget {
  final String? otpFromUrl;
  final VoidCallback? onVerificationSuccess;

  const WhatsAppVerificationModal({
    super.key,
    this.otpFromUrl,
    this.onVerificationSuccess,
  });

  @override
  State<WhatsAppVerificationModal> createState() =>
      _WhatsAppVerificationModalState();
}

class _WhatsAppVerificationModalState extends State<WhatsAppVerificationModal> {
  String _code = '';
  bool _isLoading = false;
  bool _isVerified = false;
  String? _errorMessage;

  // The last digits of the number this code would link, once the server has
  // named it. Only then can the user link, with a second tap.
  String? _phoneLastDigits;

  @override
  void initState() {
    super.initState();

    // Pre-fill OTP if provided. A link only fills in the code: the bot gives
    // a code to whoever writes to it, so nothing is sent until the user taps.
    if (widget.otpFromUrl != null && widget.otpFromUrl!.length == 6) {
      _code = widget.otpFromUrl!;
    }
  }

  // First tap: ask which number the code belongs to. Second tap, after the
  // number is shown: link it.
  Future<void> _verifyCode() async {
    if (_code.trim().isEmpty || _code.length != 6) {
      setState(() {
        _errorMessage = context.l10n.pleaseEnterThe6DigitVerificationCode;
      });
      return;
    }

    final isPreview = _phoneLastDigits == null;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      FunctionResponse response;
      try {
        response = await supabase.functions.invoke(
          'verify-whatsapp-binding',
          body: {'code': _code, if (isPreview) 'preview': true},
        );
      } on FunctionException catch (error) {
        // functions_client throws for non-2xx replies. A refusal (4xx)
        // carries the server's reason; other failures keep the generic text.
        if (error.status >= 500) rethrow;
        response = FunctionResponse(data: error.details, status: error.status);
      }

      if (!mounted) return;

      final data = response.data as Map<String, dynamic>?;

      if (response.status >= 400 || data == null) {
        // Too many wrong codes: the server refuses for a while.
        final errorMessage = data?['code'] == 'TOO_MANY_ATTEMPTS'
            ? context.l10n.tooManyAttemptsTryAgainShortly
            : data?['error'] as String? ?? context.l10n.failedToVerifyCode;
        setState(() {
          _errorMessage = errorMessage;
          _isLoading = false;
          // A refused code no longer belongs to the number that was shown.
          _phoneLastDigits = null;
        });
        return;
      }

      final phoneLastDigits = data['phoneLastDigits'];
      if (data['preview'] == true &&
          phoneLastDigits is String &&
          phoneLastDigits.isNotEmpty) {
        setState(() {
          _phoneLastDigits = phoneLastDigits;
          _isLoading = false;
        });
        return;
      }

      if (data['success'] == true) {
        setState(() {
          _isVerified = true;
          _errorMessage = null;
          _isLoading = false;
        });

        // Call success callback if provided
        widget.onVerificationSuccess?.call();
      } else {
        setState(() {
          _errorMessage =
              data['error'] as String? ?? context.l10n.invalidVerificationCode;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _errorMessage = context.l10n.failedToVerifyCodePleaseTryAgain;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
        left: 24,
        right: 24,
        top: 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _isVerified
                    ? context.l10n.whatsappVerified
                    : context.l10n.whatsappVerification,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.foreground,
                ),
              ),
              if (!_isVerified && !_isLoading)
                IconButton(
                  tooltip: context.l10n.close,
                  icon: Icon(Icons.close, color: colorScheme.mutedForeground),
                  onPressed: () => Navigator.of(context).pop(),
                ),
            ],
          ),
          const SizedBox(height: 8),

          // Description or success message
          if (_isVerified)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colorScheme.success.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle,
                    color: colorScheme.success,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      context.l10n.yourWhatsAppNumberIsSuccessfullyLinked,
                      style: TextStyle(
                        fontSize: 14,
                        color: colorScheme.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (_phoneLastDigits != null)
            Text(
              context.l10n.whatsappLinkConfirmNumber(_phoneLastDigits!),
              style: TextStyle(fontSize: 14, color: colorScheme.foreground),
            )
          else
            Text(
              _isLoading
                  ? context.l10n.verifyingYourWhatsAppNumber
                  : context.l10n.enterThe6DigitCodeFromWhatsApp,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.mutedForeground,
              ),
            ),

          const SizedBox(height: 24),

          // OTP Input (show if not verified)
          if (!_isVerified) ...[
            // The code is entered before the number is shown, not after.
            if (_phoneLastDigits == null)
              Center(
                child: AbsorbPointer(
                  absorbing: _isLoading || widget.otpFromUrl != null,
                  child: OtpInput(
                    length: 6,
                    initialValue: _code,
                    onChanged: (value) {
                      setState(() {
                        _code = value;
                        _errorMessage = null;
                      });
                    },
                  ),
                ),
              ),
            const SizedBox(height: 12),

            // Helper text or error
            if (_errorMessage != null)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.destructive.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: colorScheme.destructive,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          color: colorScheme.destructive,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (_phoneLastDigits != null)
              const SizedBox.shrink()
            else if (widget.otpFromUrl != null)
              Center(
                child: Text(
                  context.l10n.codeAutoFilledFromVerificationLink,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              )
            else
              Center(
                child: Text(
                  context.l10n.enterThe6DigitCodeFromWhatsApp,
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.mutedForeground,
                  ),
                ),
              ),

            const SizedBox(height: 24),

            // Verify button
            if (!_isLoading)
              PrimaryAdaptiveButton(
                onPressed: _code.length == 6 ? _verifyCode : null,
                child: Text(
                  _phoneLastDigits != null
                      ? context.l10n.confirm
                      : context.l10n.verify,
                ),
              )
            else
              PrimaryAdaptiveButton(
                onPressed: null,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colorScheme.onPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(context.l10n.verifying),
                  ],
                ),
              ),
          ],

          // Close button for success state
          if (_isVerified) ...[
            const SizedBox(height: 24),
            PrimaryAdaptiveButton(
              onPressed: () {
                Navigator.of(context).pop();
              },
              child: Text(context.l10n.done),
            ),
          ],
        ],
      ),
    );
  }
}

/// Show WhatsApp verification modal
Future<void> showWhatsAppVerificationModal(
  BuildContext context, {
  String? otpFromUrl,
  VoidCallback? onVerificationSuccess,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(
      context,
    ).colorScheme.surface.withValues(alpha: 0.0),
    builder: (context) {
      final colorScheme = Theme.of(context).colorScheme;
      return Container(
        decoration: BoxDecoration(
          color: colorScheme.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        // The sheet changes height between its steps.
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: WhatsAppVerificationModal(
            otpFromUrl: otpFromUrl,
            onVerificationSuccess: onVerificationSuccess,
          ),
        ),
      );
    },
  );
}
