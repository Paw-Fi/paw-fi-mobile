# Moneko Mobile Guidelines

Mobile-only rules. `../AGENTS.md` applies in full (principles, invariants, business rules, async UI, safeguards, verification). Paths here are relative to `moneko-mobile/`.

## Layout and commands

- `lib/`: `main.dart` (entry, `ProviderScope`), `core/` (theme, routing, logging, exceptions, helpers), `features/<feature>/{data,domain,presentation}`, `shared/widgets/` (reusable UI).
- Also `test/`, `assets/` (declare in `pubspec.yaml`), `android/`, `ios/`, `web/`, `analysis_options.yaml`.
- `flutter pub get`, `flutter analyze`, `dart format .`, `flutter test` (`--coverage`), `flutter run -d ios|android|chrome`.
- Release builds: `flutter build apk`, `flutter build ios --release` (needs signing), `flutter build web`.

## Code

- Data flow: `SupabaseClient` → repository → Riverpod provider → widget. Check Context7 for Flutter, Riverpod, Supabase or `adaptive_platform_ui` APIs not already used here.
- One `SupabaseClient` (initialized in `main.dart` or `supabase_provider.dart`); a repository interface per domain; RPC or REST where available; no direct table calls in widgets. Keep the URL and anon key in environment files.
- 2-space indent; small, mostly pure functions; arrow syntax for short ones. Keep widget trees shallow by composing small widgets instead of nested builders; prefer `StatelessWidget`, `ConsumerWidget` and `HookWidget`.
- `lowercase_with_underscores.dart` files, `PascalCase` widgets, `Provider`-suffixed providers, expressive unabbreviated names (`hasSession`, `isSubmitting`).
- Never use `setState`; no state or business logic in widgets. `ref.watch` for reactive reads, `ref.read` for imperative ones; `AsyncNotifier` for async work; group providers in the feature's `*_providers.dart`; watch narrowly.
- All navigation goes through the central `GoRouter` (`lib/core/app/router.dart`).
- `const` wherever possible; cache images and heavy widgets; `ListView.builder` or `SliverList` for large collections.

## UI and theming

- Reuse `lib/shared/widgets` before creating widgets. All UI uses `adaptive_platform_ui` components or extensions of them ([usage](docs/adaptive_platform_ui_widgets.md), [examples](docs/adaptive_platform_ui_widgets_example.md)).
- Use `ThemeData` and app typography; `LayoutBuilder`/`MediaQuery` for responsiveness; always support light and dark.
- The light theme is final: do not change it. Only the dark theme is being redesigned. In theming or redesign tasks, change UI only (no logic, behavior or layout semantics) unless asked.
- All colors live in `lib/core/theme/app_theme.dart` as semantic `ColorScheme` extension tokens with light and dark values. No `isDark ? a : b`, no new `Colors.*` or `Color(0x...)` in UI files. For transparency use `colorScheme.surface.withValues(alpha: 0.0)`, not `Colors.transparent`.
- Bottom sheets stand out from the background (`sheetBackground`, `sheetBorder`) and share one style (e.g. `unified_transaction_sheet`, `add_recurring_sheet`).
- Tab bars and segmented controls are full width, with theme tokens for selected and unselected text. Borders, dividers and inactive labels stay legible in dark mode.
- Auditing a page includes every child, imported and skeleton widget. "All pages" means every `*page.dart` and `*screen.dart`, folder by folder, all moved to theme tokens.

## Motion

- Every component shows, hides, expands, collapses and swaps state smoothly, including banners, sheets, cards, lists, loading, empty, error and inline states.
- Prefer implicit animations (`AnimatedSwitcher`, `AnimatedSize`, `AnimatedOpacity`, `AnimatedContainer`, `AnimatedCrossFade`), about 150–300 ms ease-in/out. Animate without layout jumps.

## Data flow

Keep this map accurate when local-first, sync or provider flows change.

**Core files:** `lib/core/local_data/moneko_database.dart` (cached and optimistic transactions, monthly summaries, outbox), `lib/core/sync/mobile_outbox_sync_provider.dart` (dispatcher), `lib/core/navigation/main_shell.dart` (sync orchestration).

**Transaction writes**

- Every transaction mutation writes SQLite and the outbox, updates providers and bumps `transactionsFeedRefreshSignalProvider` and `dashboardRefreshSignalProvider` before awaiting the backend, then invalidates or bypasses derived caches. Widgets read providers, never remote services.
- AI entry `lib/features/home/presentation/widgets/home_ai_fab.dart`: `_persistAiTransactions` calls `writeOptimisticTransaction` (`sync_status = local`, outbox holds target function and body), bumps both signals and invalidates `pocketsProvider`. Success replaces the row with the server row (synced), retryable failure stays queued, non-retryable rolls back.
- Manual income uses the same SQLite-first `create` outbox contract and returns an optimistic row before `save-income` completes; retryable failures keep the optimistic row.
- Each local mutation must reach home totals and recent rows, Pockets, wallets, calendar, household aggregates, reports and any other transaction view. Coalesce paired signals for one mutation so it reloads once.

**Sync:** the outbox drains transaction, wallet, Pocket, recurring and household mutations, then maps optimistic IDs to server IDs and marks rows synced. `MainShell` silently resyncs on auth readiness, app resume and tab switches: drain, pull deltas (`lib/core/sync/server_changes_provider.dart`), then refresh what can have changed on active/deferred tabs without blocking cached UI.

**Surfaces**

- Home: watches `dashboardCalendarTransactionsProvider`, `dashboardRecentTransactionsProvider` and `dashboardLocalOverlayTransactionsProvider`; reads through the local-first `transactionsFeedServiceProvider`; personal overlays also merge optimistic analytics state. `dashboardRefreshSignalProvider` and explicit invalidation providers clear its caches.
- Household: the same provider family with a household `DashboardScopeQuery`. Cards in `household_dashboard_lazy_widgets.dart` merge the local overlay; split-aware widgets also watch `householdSplitsProvider` and optimistic splits (`attachOptimisticSplitsForSavedExpenses` after AI save success). Its persisted caches must not self-invalidate inside their own provider body.
- Pockets: `PocketsPage` watches `pocketsProvider(currentScopeParams)`; `pockets_providers.dart` listens to both signals, invalidates or bypasses the active user's in-memory and persisted caches, and recomputes from RPC plus local transactions. Budget/envelope saves are optimistic and queued as `save_pockets_month`. Monthly totals preserve valid RPC spend when the local feed is empty, overlay pending rows, exclude recurring income, count only confirmed occurrences in the selected financial cycle, and convert aggregates while cards stay native.
- Wallets: `WalletsPage` reads `walletsPageStateProvider`, `walletsHistoryProvider` and `walletsMonthSnapshotProvider`, which bypass stale caches after wallet, dashboard or transaction signals and overlay pending local rows onto RPC results. Pending rows update month income/spending, plus their own wallet's balance and net worth; a row without a listed wallet changes no balance or net worth. Wallet mutations queue through outbox `invoke_function` with persisted optimistic cache entries.

**Common faults**

- Provider-family keys must match at every read, override, invalidation and refresh site: user ID, scope, selected currencies, display currency, financial-cycle dates, bootstrap flags.
- Trace each user-facing value from storage through overlay, remote response, keys, cache and aggregate to widget. An empty source must never erase a valid value from another.

## Tests

- `flutter_test` unit and widget tests under `test/<feature>/<file>_test.dart`, mirroring `lib/`; mock external services, including Supabase, with local fakes. Cover critical paths, providers and repositories; every Riverpod provider has at least one test.
- Widget tests interact like a user: `ensureVisible` or scroll before tapping, settle navigation and animations, and separate harness visibility problems from real regressions.
- When a text assertion fails, first find whether runtime uses generated localization, an extension or hardcoded copy. Remove obsolete expectations only after confirming the runtime source; ask if intent is ambiguous.
- For shared transaction read/write or sync contracts, also exercise the real Mobile service through `../moneko-web/supabase/tests/local/README.md` (disposable database, separate from `flutter test`).

## Commits and pull requests

- Prefer Conventional Commits: `feat:`, `fix:`, `refactor:`, `test:`, `docs:`.
- PRs include a clear description, linked issue, test updates and screenshots for UI changes. `flutter analyze` and `flutter test` pass before requesting review.
