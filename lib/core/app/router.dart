import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/avatar/presentation/pages/avatar_customizer_screen.dart';
import 'package:moneko/features/subscription/presentation/pages/plan_selection_page.dart';
import 'package:moneko/features/subscription/presentation/pages/paywall_screen.dart';
import 'package:moneko/features/subscription/presentation/providers/subscription_provider.dart';
import 'package:moneko/features/subscription/presentation/widgets/plus_locked_sheet.dart';
import 'package:moneko/core/navigation/main_shell.dart';
import 'package:moneko/core/navigation/pending_space_link.dart';
import 'package:moneko/core/app/app_initialization_provider_v2.dart';
import 'package:moneko/core/monitoring/auth_logout_debug_telemetry.dart';
import 'package:moneko/core/ui/pages/splash_screen.dart';
import 'package:moneko/features/households/presentation/pages/household_invites_page.dart';
import 'package:moneko/features/households/presentation/pages/household_join_page.dart';
import 'package:moneko/features/households/presentation/pages/household_members_page.dart';
import 'package:moneko/features/onboarding/data/onboarding_account_state.dart';
import 'package:moneko/features/onboarding/data/onboarding_preauth_draft_store.dart';
import 'package:moneko/features/onboarding/presentation/pages/account_check_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_flow_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_first_run_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_heard_about_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intent_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_intro_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_username_page.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/households/presentation/pages/household_settings_page.dart';
import 'package:moneko/features/households/presentation/pages/settlement_history_page.dart';
import 'package:moneko/features/home/presentation/state/state.dart';
import 'package:moneko/features/home/presentation/pages/currency_rates_page.dart';
import 'package:moneko/features/home/presentation/pages/transactions_page.dart';
import 'package:moneko/features/insights/presentation/pages/monthly_report_page.dart';
import 'package:moneko/features/insights/presentation/state/monthly_report_provider.dart';
import 'package:moneko/features/import/presentation/pages/import_wizard_page.dart';
import 'package:moneko/features/import_review/presentation/pages/import_review_page.dart';
import 'package:moneko/features/wallets/presentation/pages/bank_connections_page.dart';
import 'package:moneko/features/profile/presentation/pages/email_import_settings_page.dart';
import 'package:moneko/features/year_review/year_review_page.dart';
import 'package:moneko/core/preview/preview_mode_provider.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_pre_auth_flow_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_account_preparing_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/onboarding_save_budget_page.dart';
import 'package:moneko/features/onboarding/presentation/pages/space_link_page.dart';
import 'package:moneko/features/app_lock/presentation/app_lock_controller.dart';
import 'package:moneko/features/app_lock/presentation/pages/app_lock_page.dart';
import 'package:moneko/core/constants/deep_links.dart';
import 'package:moneko/core/util/constants.dart';

import '../ui/pages/error_page.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';

part 'router.g.dart';

MonthlyReportQuery? _monthlyReportQueryFromUriOrNull(Uri uri) {
  return uri.queryParameters.containsKey('month')
      ? monthlyReportQueryFromUri(uri)
      : null;
}

/// Global navigator key for accessing navigator from anywhere
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

const dashboardTransactionsRouteName = 'dashboard-transactions';
typedef DashboardTransactionsPeriod = ({
  DateTime start,
  DateTime end,
  String? householdId,
});

extension DashboardTransactionsRouteExtra on DashboardTransactionsPeriod {
  Map<String, String?> toRouteExtra() => {
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
    'householdId': householdId,
  };
}

DashboardTransactionsPeriod? _dashboardTransactionsPeriodFromExtra(
  Object? extra,
) {
  if (extra is DashboardTransactionsPeriod) return extra;
  if (extra case {
    'start': final String startValue,
    'end': final String endValue,
    'householdId': final String? householdId,
  }) {
    final start = DateTime.tryParse(startValue);
    final end = DateTime.tryParse(endValue);
    if (start != null && end != null && !end.isBefore(start)) {
      return (start: start, end: end, householdId: householdId);
    }
  }
  return null;
}

GoRoute dashboardTransactionsRoute() => GoRoute(
  path: '/dashboard/transactions',
  name: dashboardTransactionsRouteName,
  redirect: (context, state) =>
      _dashboardTransactionsPeriodFromExtra(state.extra) == null
      ? '/dashboard'
      : null,
  builder: (context, state) {
    final period = _dashboardTransactionsPeriodFromExtra(state.extra);
    if (period == null) {
      // Restored imperative matches can reach the builder without a redirect.
      if (ModalRoute.isCurrentOf(context) == true) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && ModalRoute.isCurrentOf(context) == true) {
            context.go('/dashboard');
          }
        });
      }
      return const SizedBox.shrink();
    }
    return TransactionsPage(
      householdId: period.householdId,
      enableDateFilter: true,
      initialStartDate: period.start,
      initialEndDate: period.end,
    );
  },
);

GoRoute yearReviewRoute() => GoRoute(
  path: '/year-in-review/:year',
  redirect: (context, state) =>
      DeepLinks.yearInReview(state.pathParameters['year']) == null
      ? '/dashboard'
      : null,
  // A dialog: swiping from the edge belongs to the story.
  pageBuilder: (context, state) => MaterialPage<void>(
    key: state.pageKey,
    fullscreenDialog: true,
    child: YearReviewPage(
      year: DeepLinks.yearInReview(state.pathParameters['year'])!,
      source: state.uri.queryParameters['from'] ?? 'link',
    ),
  ),
);

@riverpod
GoRouter router(RouterRef ref) {
  ref.keepAlive();
  final routerNotifier = RouterNotifier(ref);
  ref.onDispose(routerNotifier.dispose);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/splash',
    refreshListenable: routerNotifier,
    routes: [
      // Splash Screen Route
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),

      // Fatal error page
      GoRoute(
        path: '/error',
        builder: (context, state) {
          final initStateV2 = ref.read(appInitializationV2Provider);
          final exception = state.extra is Exception
              ? state.extra as Exception
              : initStateV2.error;
          return ErrorPage(
            exception,
            details: initStateV2.errorMessage,
            stackTrace: initStateV2.errorStackTrace,
          );
        },
      ),

      // Home/Dashboard Route
      GoRoute(path: '/', redirect: (context, state) => '/dashboard'),
      GoRoute(
        path: '/dashboard',
        builder: (context, state) => const MainShell(),
      ),
      dashboardTransactionsRoute(),
      GoRoute(
        path: '/currency-rates',
        builder: (context, state) => const PlusFeatureGuard(
          feature: PlusFeature.liveExchangeRates,
          child: CurrencyRatesPage(),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/balance',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.balance,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/safe-spend',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.safeSpend,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/spending',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.spending,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/budget',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.budget,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/savings',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.savings,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/categories',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.categories,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
            selectedCategoryName: state.uri.queryParameters['name'],
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/recurring',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDetailPage(
            kind: MonthlyReportDetailKind.recurring,
            query: _monthlyReportQueryFromUriOrNull(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/insights/monthly-report/drilldown',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.healthDetails,
          child: MonthlyReportDrillDownPage(
            query: _monthlyReportQueryFromUriOrNull(state.uri),
            title: state.uri.queryParameters['title'],
            subtitle: state.uri.queryParameters['subtitle'],
            sourceTransactionIds: state.uri.queryParameters['ids'],
            recurringId: state.uri.queryParameters['recurringId'],
          ),
        ),
      ),

      yearReviewRoute(),

      // Auth Routes
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
        path: '/register',
        builder: (context, state) => const RegisterScreen(),
      ),
      GoRoute(
        path: '/auth/callback',
        builder: (context, state) {
          final next = state.uri.queryParameters['next'];
          return AuthCallbackScreen(next: next);
        },
      ),
      GoRoute(
        path: '/app-lock',
        builder: (context, state) {
          return AppLockPage(from: state.uri.queryParameters['from']);
        },
      ),
      GoRoute(
        path: '/import-review/:reviewId',
        builder: (context, state) => ImportReviewPage(
          reviewId: state.pathParameters['reviewId'] ?? '',
          token: state.extra is String ? state.extra! as String : null,
        ),
      ),
      GoRoute(
        path: '/bank-connections',
        builder: (context, state) => BankConnectionsPage(
          initialConnectionId: state.uri.queryParameters['connection_id'],
        ),
      ),
      GoRoute(
        path: '/email-import-settings',
        builder: (context, state) => PlusFeatureGuard(
          feature: PlusFeature.emailReceiptImport,
          child: EmailImportSettingsPage(
            initialSenderEmail: state.uri.queryParameters['email'],
          ),
        ),
      ),

      // Subscription / Paywall
      GoRoute(
        path: '/plus-locked',
        pageBuilder: (context, state) {
          final featureName = state.uri.queryParameters['feature'];
          PlusFeature? highlightedFeature;
          for (final feature in PlusFeature.values) {
            if (feature.name == featureName) highlightedFeature = feature;
          }
          return CustomTransitionPage<void>(
            key: state.pageKey,
            fullscreenDialog: true,
            child: PlusLockedSheet(highlightedFeature: highlightedFeature),
            transitionDuration: const Duration(milliseconds: 250),
            reverseTransitionDuration: const Duration(milliseconds: 200),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) =>
                    SlideTransition(
                      position:
                          Tween(begin: const Offset(0, 1), end: Offset.zero)
                              .chain(CurveTween(curve: Curves.easeOutCubic))
                              .animate(animation),
                      child: child,
                    ),
          );
        },
      ),
      GoRoute(
        path: '/paywall',
        builder: (context, state) {
          final modeStr = state.uri.queryParameters['mode'];
          return PaywallScreen(mode: PaywallModeX.fromQuery(modeStr));
        },
      ),
      GoRoute(
        path: '/plan-selection',
        builder: (context, state) {
          final mode = state.uri.queryParameters['mode'];
          return PlanSelectionPage(
            mode: PlanSelectionModeX.fromQuery(mode),
            preferredPlanId: state.uri.queryParameters['plan'],
          );
        },
      ),

      GoRoute(
        path: '/import',
        builder: (context, state) => const ImportWizardPage(),
      ),

      // Deep link routes - show dashboard so sheet appears on a valid page
      GoRoute(
        path: '/expense/:id',
        redirect: (context, state) {
          return '/dashboard';
        },
      ),
      GoRoute(
        path: '/budget/:id',
        redirect: (context, state) {
          return '/dashboard';
        },
      ),
      GoRoute(
        path: '/split/:id',
        redirect: (context, state) {
          return '/dashboard';
        },
      ),

      // Household join page (with optional token query param)
      GoRoute(
        path: '/households/join',
        builder: (context, state) {
          final token = state.uri.queryParameters['token'];
          return HouseholdJoinPage(initialToken: token);
        },
      ),

      // Household routes (household overview moved to home page "For Us" mode)
      GoRoute(
        path: '/households/:householdId/invites',
        builder: (context, state) {
          final householdId = state.pathParameters['householdId'] ?? '';
          return HouseholdInvitesPage(householdId: householdId);
        },
      ),
      GoRoute(
        path: '/households/:householdId/members',
        builder: (context, state) {
          final householdId = state.pathParameters['householdId'] ?? '';
          return HouseholdMembersPage(householdId: householdId);
        },
      ),
      GoRoute(
        path: '/households/:householdId/settings',
        builder: (context, state) {
          final householdId = state.pathParameters['householdId'] ?? '';
          return HouseholdSettingsPage(householdId: householdId);
        },
      ),
      GoRoute(
        path: '/households/:householdId/settlements',
        builder: (context, state) {
          final householdId = state.pathParameters['householdId'] ?? '';
          return SettlementHistoryPage(householdId: householdId);
        },
      ),

      // Opens or joins the Space a link asked for, before any setup
      GoRoute(
        path: spaceLinkLocation,
        builder: (context, state) => const SpaceLinkPage(),
      ),
      GoRoute(
        path: accountCheckLocation,
        builder: (context, state) => const AccountCheckPage(),
      ),

      // Onboarding Routes
      GoRoute(
        path: '/avatar',
        builder: (context, state) => const AvatarCustomizerScreen(),
      ),
      GoRoute(
        path: '/onboarding',
        builder: (context, state) {
          final stage = state.uri.queryParameters['stage'];
          final debugPost =
              kDebugMode && state.uri.queryParameters['debug'] == 'post';
          if (stage == 'intro') {
            return const OnboardingIntroPage();
          }
          if (stage == 'pre') {
            return const OnboardingPreAuthFlowPage();
          }
          if (stage == 'save_budget') {
            return const OnboardingSaveBudgetPage();
          }
          if (stage == 'heard_about') {
            return const OnboardingHeardAboutPage();
          }
          if (stage == 'prepare') {
            return const OnboardingAccountPreparingPage();
          }
          if (stage == 'post') {
            return const OnboardingUsernameGate(
              child: OnboardingFirstRunPage(),
            );
          }
          return debugPost
              ? const OnboardingFlowPage(debugForcePostFlow: true)
              : const OnboardingIntentPage();
        },
      ),
      // Catch-all route for deep links with UUID patterns (expense, budget, split IDs)
      // This handles paths like /{uuid} that come from moneko://expense/{uuid}
      GoRoute(
        path: '/:id',
        redirect: (context, state) {
          return '/dashboard';
        },
      ),
    ],
    redirect: (context, state) {
      try {
        AuthLogoutDebugTelemetry.rememberRoute(state.matchedLocation);
        final auth = ref.read(authProvider);
        final subscriptionAsync = ref.read(subscriptionNotifierProvider);
        final prefs = ref.read(sharedPreferencesProvider);
        final previewMode = ref.read(previewModeProvider);
        final appLock = ref.read(appLockControllerProvider);
        final spaceLink = ref.read(pendingSpaceLinkProvider);
        final requiresSingleOwnerReauthentication =
            prefs.getBool(Constants.singleOwnerReauthenticationRequiredKey) ??
            false;
        final appInitStateV2 = ref.read(appInitializationV2Provider);

        // Handle invitation universal links - redirect to home page
        // The invitation modal is shown by deep_link_service.dart on top of the home page
        if (state.matchedLocation.startsWith('/invites/')) {
          // Redirect to home page where modal will be shown
          return '/';
        }

        final isAuthenticated = !auth.isEmpty;
        final isPreview = previewMode.isActive;
        final onboardingStage = state.uri.queryParameters['stage'];
        final isDebugPostBypass =
            kDebugMode && state.uri.queryParameters['debug'] == 'post';
        final isOnSplashPage = state.matchedLocation == '/splash';
        final isOnAuthPage =
            state.matchedLocation == '/login' ||
            state.matchedLocation == '/register' ||
            state.matchedLocation.startsWith('/auth/callback');
        final isOnAppLockPage = state.matchedLocation == '/app-lock';
        final isOnOnboardingPage = state.matchedLocation == '/onboarding';
        final isOnPaywallPage = state.matchedLocation == '/paywall';
        final isOnPostOnboardingPlansPage =
            state.matchedLocation == '/plus-locked' ||
            state.matchedLocation == '/plan-selection';
        final isOnErrorPage = state.matchedLocation == '/error';
        final isPublicImportReview = state.matchedLocation.startsWith(
          '/import-review/',
        );

        final hasActiveSubscription = subscriptionAsync.maybeWhen(
          data: (subscription) => subscription?.isSubscribed ?? false,
          orElse: () => false,
        );

        // V2: Surface fatal initialization failures ONLY if no cached data available
        if (!isPublicImportReview &&
            appInitStateV2.state == AppInitState.failed &&
            appInitStateV2.data == null) {
          if (!isOnErrorPage) {
            return '/error';
          }
          return null;
        }

        // V2: Don't block on splash - navigate immediately after auth check
        // Splash screen only shown briefly during initial app load
        if (isOnSplashPage) {
          if (isPreview) {
            return '/dashboard';
          }
          if (isAuthenticated) {
            return signedInLocation(prefs, auth.uid, spaceLink: spaceLink);
          }
          if (requiresSingleOwnerReauthentication) return '/login';
          return guestLocation(prefs, spaceLink: spaceLink);
        }

        // Allow auth callback to proceed
        if (state.matchedLocation.startsWith('/auth/callback')) {
          return null;
        }

        if (!isPublicImportReview &&
            !isAuthenticated &&
            requiresSingleOwnerReauthentication) {
          return isOnAuthPage ? null : '/login';
        }

        if (isOnAppLockPage) {
          if (!isAuthenticated || !appLock.shouldBlockApp) {
            final from = state.uri.queryParameters['from'];
            if (from != null &&
                from.isNotEmpty &&
                from != '/app-lock' &&
                !from.startsWith('/app-lock?')) {
              return from;
            }
            return '/dashboard';
          }
          return null;
        }

        if (isAuthenticated && !isPreview && !isPublicImportReview) {
          final account = OnboardingAccountState(prefs, auth.uid);
          final home = signedInLocation(
            prefs,
            auth.uid,
            spaceLink: spaceLink,
          );
          // A waiting Space and the account check come before every other
          // screen; once they are settled their pages lead on.
          if (home == spaceLinkLocation || home == accountCheckLocation) {
            return state.matchedLocation == home ? null : home;
          }
          // Asked before anything else of the setup, and only once.
          if (home == onboardingHeardAboutLocation) {
            return isOnOnboardingPage && onboardingStage == 'heard_about'
                ? null
                : home;
          }
          if (isOnAuthPage ||
              state.matchedLocation == spaceLinkLocation ||
              state.matchedLocation == accountCheckLocation) {
            return home;
          }
          if (isOnOnboardingPage) {
            final draft = OnboardingPreauthDraftStore(prefs, uid: auth.uid);
            return switch (onboardingStage) {
              // A plan can be finished at any time, also from Home.
              'pre' => null,
              'prepare' when draft.isReadyToPrepare => null,
              'prepare' when draft.isPreauthCompleted() =>
                onboardingBudgetLocation,
              _ when account.isCompleted => dashboardLocation,
              null => null,
              'post' when home != onboardingPrepareLocation => null,
              'prepare' when account.hasEntered => dashboardLocation,
              _ when account.hasEntered => onboardingPostLocation,
              _ => home,
            };
          }
          // First-run setup is not finished: nothing but its own plan pages
          // may be opened yet.
          if (home != dashboardLocation &&
              !(home == onboardingPostLocation &&
                  isOnPostOnboardingPlansPage)) {
            return home;
          }
        }

        if (!isAuthenticated &&
            !isPreview &&
            !isPublicImportReview &&
            !isOnAuthPage) {
          final home = guestLocation(prefs, spaceLink: spaceLink);
          if (home == spaceLinkLocation) {
            return state.matchedLocation == home ? null : home;
          }
          if (isDebugPostBypass) return null;
          // Guests may go back to the choice and forward again.
          final isGuestPage =
              isOnOnboardingPage &&
              (onboardingStage == null ||
                  onboardingStage == 'intro' ||
                  onboardingStage == 'pre' ||
                  onboardingStage == 'save_budget');
          return isGuestPage || state.matchedLocation == '/avatar'
              ? null
              : home;
        }

        // App lock is enforced as a root overlay in App.builder. Do not route
        // to /app-lock here or imperative child Navigator stacks are replaced.

        // Leave paywall after access activates. Free/expired users may open it
        // manually from feature locks or membership settings.
        if (!kIsWeb && isOnPaywallPage && isAuthenticated) {
          if (hasActiveSubscription) return '/dashboard';
          return null;
        }

        // Allow navigation (includes when subscription is loading)
        return null;
      } catch (e, s) {
        // Record non-fatal to Crashlytics for production observability
        try {
          FirebaseCrashlytics.instance.recordError(
            e,
            s,
            fatal: false,
            reason: 'router_redirect_error',
          );
        } catch (_) {}

        return '/splash';
      }
    },
    errorBuilder: (context, state) => ErrorPage(state.error),
  );
}

class RouterNotifier extends ChangeNotifier {
  final Ref _ref;

  RouterNotifier(this._ref) {
    _claimGuestDraft(_ref.read(authProvider));
    // Listen to auth changes which triggers router rebuild
    _ref.listen<AppUser>(authProvider, (previous, next) {
      _claimGuestDraft(next);
      // Reset initialization when auth changes
      if (previous?.uid != next.uid) {
        if (previous != null && !previous.isEmpty) {
          // Saved for the device, not the account: the next one would start
          // with the currencies of the one that left.
          unawaited(_ref.read(currencyPreferenceServiceProvider).clearAll());
        }
        // If logging out (going from authenticated to not authenticated)
        if (previous != null && !previous.isEmpty && next.isEmpty) {
          _ref.read(appInitializationV2Provider.notifier).onLogout();
          _ref.read(widgetSyncStateProvider.notifier).reset();
        } else {
          // Reset initialization for login (not logout)
          _ref.read(appInitializationV2Provider.notifier).reset();
        }
      }
      // Last: whoever the route asks for this account finds its start running.
      notifyListeners();
    });

    // Listen to app initialization state changes (V2)
    _ref.listen<AppInitializationState>(
      appInitializationV2Provider,
      (_, __) => notifyListeners(),
    );

    // Keep routing reactive to subscription/preview changes while app is open.
    _ref.listen<bool>(
      subscriptionGateStatusProvider.select((status) => status.requiresPaywall),
      (_, __) => notifyListeners(),
    );
    _ref.listen<bool>(
      subscriptionGateStatusProvider.select((status) => status.isLoading),
      (_, __) => notifyListeners(),
    );
    _ref.listen<PendingSpaceLink?>(
      pendingSpaceLinkProvider,
      (_, __) => notifyListeners(),
    );
    _ref.listen<PreviewModeState>(
      previewModeProvider,
      (_, __) => notifyListeners(),
    );
    _ref.listen<AppLockState>(
      appLockControllerProvider,
      (_, __) => notifyListeners(),
    );
  }

  void _claimGuestDraft(AppUser user) => claimGuestDraftForKnownAccount(
        _ref.read(sharedPreferencesProvider),
        user.uid,
      );
}
