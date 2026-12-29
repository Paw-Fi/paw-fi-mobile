import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart'
    show InAppBrowser, WebUri;
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:moneko/core/app/locale_provider.dart';
import 'package:moneko/core/l10n/l10n.dart';
import 'package:moneko/core/navigation/navigation_providers.dart';
import 'package:moneko/core/sync/mobile_outbox_sync_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/core/theme/widget_text_styles.dart';
import 'package:moneko/core/util/constants.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/home/presentation/state/view_mode_provider.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/year_review/year_review_status.dart';
import 'package:moneko/features/year_review/year_review_web_view.dart';

enum _Phase { loading, shown, leaving, failed }

/// The Year in Review: the page of the browser, with the sign-in, the language
/// and the theme of the app.
class YearReviewPage extends HookConsumerWidget {
  const YearReviewPage({super.key, required this.year, required this.source});

  final int year;

  /// Where the user came from. It is counted, nothing more.
  final String source;

  static String location(int year, {required String from}) =>
      '/year-in-review/$year?from=$from';

  /// Opens the review over the current page.
  static void open(BuildContext context, String location) {
    final router = GoRouter.of(context);
    final top = router.routerDelegate.currentConfiguration.last.matchedLocation;
    // The same link was tapped again.
    if (top == Uri.parse(location).path) return;
    unawaited(router.push<void>(location));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final phase = useState(_Phase.loading);
    final pageColor = useState<Color?>(null);
    final webView = useState(GlobalKey<YearReviewWebViewState>());
    final hasLeft = useRef(false);
    final uid = useMemoized(() => ref.read(authProvider).uid);
    final language = resolveSupportedAppLocale(
      Localizations.localeOf(context),
    ).toString();
    final uri = Uri.parse(Constants.dashboardUrl).replace(
      path: '/year-in-review/$year',
      queryParameters: {'from': source, 'lang': language},
    );

    Future<Map<String, String>?> session() async {
      final auth = ref.read(supabaseClientProvider).auth;
      var current = auth.currentSession;
      if (current?.isExpired ?? false) {
        current = (await auth.refreshSession()).session;
      }
      if (current == null || current.user.id != uid || !context.mounted) {
        return null;
      }
      return {
        'accessToken': current.accessToken,
        'language': language,
        'theme': Theme.of(context).brightness.name,
      };
    }

    void leave(YearReviewExit exit) {
      if (hasLeft.value) return;
      hasLeft.value = true;
      // It counts as opened now.
      unawaited(ref.read(yearReviewStatusProvider.notifier).refresh());
      if (exit == YearReviewExit.pockets) {
        // The review is about the Pockets of Personal.
        ref.read(viewModeProvider.notifier).setPersonalMode();
        ref.read(mainShellTabIndexProvider.notifier).state = 2;
        return context.go('/dashboard');
      }
      context.canPop() ? context.pop() : context.go('/dashboard');
    }

    void close() {
      final page = webView.value.currentState;
      page == null
          ? leave(YearReviewExit.close)
          : page.leave(YearReviewExit.close);
    }

    // Not with `launchUrl`: on Android this link belongs to the app itself.
    void openInBrowser(Uri uri) =>
        unawaited(InAppBrowser.openWithSystemBrowser(url: WebUri.uri(uri)));

    void retry() {
      webView.value = GlobalKey<YearReviewWebViewState>();
      phase.value = _Phase.loading;
    }

    final color = switch (phase.value) {
      _Phase.shown => pageColor.value ?? colorScheme.yearReviewCard,
      _ => colorScheme.yearReviewCard,
    };
    final isDark =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    final isCovered = phase.value != _Phase.shown;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) close();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: (isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(statusBarColor: colorScheme.surface.withValues(alpha: 0)),
        child: Material(
          color: color,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (phase.value != _Phase.failed)
                ExcludeSemantics(
                  excluding: isCovered,
                  child: YearReviewWebView(
                    key: webView.value,
                    uri: uri.replace(
                      queryParameters: {...uri.queryParameters, 'app': '1'},
                    ),
                    session: session,
                    onReady: () => phase.value = _Phase.shown,
                    onFailed: () => phase.value = _Phase.failed,
                    onColor: (color) => pageColor.value = color,
                    onChanged: () =>
                        unawaited(ref.read(serverSavedRowsPullProvider)()),
                    onLeaving: () => phase.value = _Phase.leaving,
                    onLeave: leave,
                    onLink: openInBrowser,
                  ),
                ),
              AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 250),
                child: isCovered
                    ? _Cover(
                        key: ValueKey(phase.value),
                        hasFailed: phase.value == _Phase.failed,
                        onRetry: retry,
                        onBrowser: () => openInBrowser(uri),
                        onClose: close,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// In front of the page until it has taken over and while it finishes, or
/// instead of it.
class _Cover extends StatelessWidget {
  const _Cover({
    super.key,
    required this.hasFailed,
    required this.onRetry,
    required this.onBrowser,
    required this.onClose,
  });

  final bool hasFailed;
  final VoidCallback onRetry;
  final VoidCallback onBrowser;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ink = colorScheme.yearReviewCardInk;
    final l10n = context.l10n;
    return Material(
      color: colorScheme.yearReviewCard,
      child: SafeArea(
        child: Stack(
          children: [
            Center(
              child: hasFailed
                  ? SingleChildScrollView(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              l10n.errorLoadingData,
                              textAlign: TextAlign.center,
                              style: WidgetTextStyles.roundedNumber(
                                theme,
                                baseStyle: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                  color: ink,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 24),
                          FilledButton(
                            onPressed: onRetry,
                            style: FilledButton.styleFrom(
                              backgroundColor: colorScheme.yearReviewButton,
                              foregroundColor: colorScheme.yearReviewButtonInk,
                              minimumSize: const Size(64, 52),
                            ),
                            child: Text(l10n.retry),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: onBrowser,
                            style: TextButton.styleFrom(
                              foregroundColor: ink,
                              minimumSize: const Size(64, 48),
                            ),
                            child: Text(l10n.yearReviewOpenInBrowser),
                          ),
                        ],
                      ),
                    )
                  : CircularProgressIndicator(
                      color: ink,
                      semanticsLabel: l10n.loading,
                    ),
            ),
            PositionedDirectional(
              top: 4,
              end: 8,
              child: IconButton(
                onPressed: onClose,
                tooltip: l10n.close,
                icon: Icon(Icons.close_rounded, color: ink, size: 26),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
