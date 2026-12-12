import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection.dart';
import 'package:moneko/features/home/presentation/state/home_period_selection_provider.dart';

class _FakeHomePeriodSelectionStore extends HomePeriodSelectionStore {
  _FakeHomePeriodSelectionStore(this.stored);

  HomePeriodSelectionState? stored;
  HomePeriodSelectionState? saved;

  @override
  Future<HomePeriodSelectionState?> load(String userId) async => stored;

  @override
  Future<void> save(String userId, HomePeriodSelectionState state) async {
    saved = state;
    stored = state;
  }
}

void main() {
  final now = DateTime(2026, 7, 26, 12);

  test('defaults to the current financial cycle in monthly mode', () {
    final store = _FakeHomePeriodSelectionStore(null);
    final container = ProviderContainer(
      overrides: [
        homePeriodSelectionStoreProvider.overrideWithValue(store),
        homePeriodClockProvider.overrideWithValue(() => now),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(15),
      ],
    );
    addTearDown(container.dispose);

    final state = container.read(homePeriodSelectionProvider('user'));
    expect(state.mode, HomePeriodMode.monthly);
    expect(state.selectedDate, DateTime(2026, 7, 15));
  });

  for (final mode in HomePeriodMode.values) {
    test('a fresh ${mode.name} launch ignores the previous date', () async {
      final store = _FakeHomePeriodSelectionStore(
        HomePeriodSelectionState(
          mode: mode,
          selectedDate: DateTime(2026, 5, 15),
          isHydrated: true,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          homePeriodSelectionStoreProvider.overrideWithValue(store),
          homePeriodClockProvider.overrideWithValue(() => DateTime(2026, 7, 8)),
          homePeriodFinancialMonthStartDayProvider.overrideWithValue(15),
        ],
      );
      addTearDown(container.dispose);
      final provider = homePeriodSelectionProvider('user');

      container.read(provider);
      await Future<void>.delayed(Duration.zero);

      final state = container.read(provider);
      expect(state.isHydrated, isTrue);
      expect(state.mode, mode);
      expect(
        state.selectedDate,
        mode == HomePeriodMode.daily
            ? DateTime(2026, 7, 8)
            : DateTime(2026, 6, 15),
      );
    });
  }

  test('selecting a day persists one normalized state transition', () async {
    final store = _FakeHomePeriodSelectionStore(null);
    final container = ProviderContainer(
      overrides: [
        homePeriodSelectionStoreProvider.overrideWithValue(store),
        homePeriodClockProvider.overrideWithValue(() => now),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(15),
      ],
    );
    addTearDown(container.dispose);

    await container
        .read(homePeriodSelectionProvider('user').notifier)
        .select(DateTime(2026, 7, 20, 14));

    final state = container.read(homePeriodSelectionProvider('user'));
    expect(state.mode, HomePeriodMode.monthly);
    expect(state.selectedDate, DateTime(2026, 7, 15));
    expect(store.saved, state);
  });

  test('changing mode converts and persists atomically', () async {
    final store = _FakeHomePeriodSelectionStore(
      HomePeriodSelectionState(
        mode: HomePeriodMode.monthly,
        selectedDate: DateTime(2026, 5, 15),
        isHydrated: true,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        homePeriodSelectionStoreProvider.overrideWithValue(store),
        homePeriodClockProvider.overrideWithValue(() => now),
        homePeriodFinancialMonthStartDayProvider.overrideWithValue(15),
      ],
    );
    addTearDown(container.dispose);

    container.read(homePeriodSelectionProvider('user'));
    await Future<void>.delayed(Duration.zero);

    await container
        .read(homePeriodSelectionProvider('user').notifier)
        .select(DateTime(2026, 5, 15));
    await container
        .read(homePeriodSelectionProvider('user').notifier)
        .setMode(HomePeriodMode.daily);

    final state = container.read(homePeriodSelectionProvider('user'));
    expect(state.mode, HomePeriodMode.daily);
    expect(state.selectedDate, DateTime(2026, 5, 26));
    expect(store.saved, state);
  });

  test(
    'calendar metadata refresh preserves the browsed cycle in session',
    () async {
      final startDay = StateProvider((ref) => 15);
      var clock = now;
      final container = ProviderContainer(
        overrides: [
          homePeriodSelectionStoreProvider.overrideWithValue(
            _FakeHomePeriodSelectionStore(null),
          ),
          homePeriodClockProvider.overrideWithValue(() => clock),
          homePeriodFinancialMonthStartDayProvider.overrideWith(
            (ref) => ref.watch(startDay),
          ),
          homePeriodActiveUserIdProvider.overrideWithValue('user'),
        ],
      );
      addTearDown(container.dispose);
      final provider = homePeriodSelectionProvider('user');
      container.listen(provider, (_, __) {});
      await container.read(provider.notifier).select(DateTime(2026, 5, 15));

      clock = DateTime(2026, 8, 1);
      expect(container.read(provider).selectedDate, DateTime(2026, 5, 15));
      container.read(startDay.notifier).state = 20;
      await container.pump();

      expect(container.read(provider).isHydrated, isTrue);
      expect(container.read(provider).selectedDate, DateTime(2026, 5, 20));
    },
  );
}
