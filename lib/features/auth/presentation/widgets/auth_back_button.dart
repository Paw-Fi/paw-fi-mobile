import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/theme/app_theme.dart';

/// Leaves sign-in or sign-up for whatever the guest was doing before: a Space
/// invitation, their setup, or the first choice. The router knows which.
class AuthBackButton extends StatelessWidget {
  const AuthBackButton({super.key});

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: IconButton(
      onPressed: () => context.go('/splash'),
      tooltip: context.l10n.back,
      icon: Icon(
        Icons.arrow_back_rounded,
        color: Theme.of(context).colorScheme.foreground,
      ),
    ),
  );
}
