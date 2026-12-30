import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:moneko/core/app/app_user_context_provider.dart';
import 'package:moneko/core/theme/app_theme.dart';
import 'package:moneko/features/auth/auth.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/bank_payments/presentation/providers/bank_payment_questions_provider.dart';
import 'package:moneko/features/households/domain/entities/household.dart';
import 'package:moneko/features/households/presentation/providers/household_providers.dart';
import 'package:moneko/features/households/presentation/providers/selected_household_provider.dart';
import 'package:moneko/features/privacy/data/ai_processing_consent_repository.dart';
import 'package:moneko/features/privacy/presentation/ai_processing_consent_provider.dart';
import 'package:moneko/features/wallets/domain/entities/wallet.dart';
import 'package:moneko/features/wallets/presentation/providers/wallet_providers.dart';
import 'package:moneko/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthClientOptions, SupabaseClient;

class _Auth extends Auth {
  @override
  AppUser build() => const AppUser(uid: 'owner', email: 'o@x.test');
}

class FakeConsent implements AiProcessingConsentRepository {
  FakeConsent({this.isGranted = false});

  bool isGranted;

  @override
  Future<Object?> getConsent(String userId) async => {
    'user_id': userId,
    'granted': isGranted,
    'disclosure_version': isGranted ? aiProcessingDisclosureVersion : null,
    'granted_at': isGranted ? '2026-12-01T00:00:00Z' : null,
    'revoked_at': null,
  };

  @override
  Future<Object?> setConsent(String userId, bool granted) async {
    isGranted = granted;
    return getConsent(userId);
  }
}

/// The notifier without its database and server. It lists what [asked] says,
/// less what was answered.
class FakeBankPaymentQuestions extends BankPaymentQuestionsNotifier {
  FakeBankPaymentQuestions(this.asked);

  /// A list as the server sends it, null before the first read, or an error.
  Object? asked;

  /// In the order they were given.
  final answers = <(String, String?)>[];
  Object? answerError;

  /// What [separate] returns, or throws.
  Object? separated;
  int refreshes = 0;
  int sortings = 0;
  final _settled = <String>{};

  BankPaymentQuestions? _open() => switch (asked) {
    null => null,
    final Map<String, dynamic> list => BankPaymentQuestions.fromJson(
      list,
    ).without(_settled),
    final error => throw error,
  };

  @override
  Future<BankPaymentQuestions?> build() async =>
      asked is Map<String, dynamic> ? _open() : null;

  @override
  Future<void> refresh() async {
    refreshes++;
    state = await AsyncValue.guard(() async => _open());
  }

  @override
  Future<void> sortWithAi() async {
    sortings++;
    asked = {...asked! as Map<String, dynamic>, 'has_unsorted': false};
    await refresh();
  }

  @override
  Future<String> answer(
    String key,
    String? value, {
    BankPaymentItem? item,
  }) async {
    if (answerError case final error?) throw error;
    answers.add((key, value));
    value == null ? _settled.remove(key) : _settled.add(key);
    state = AsyncData(_open());
    return 'answer_${answers.length}';
  }

  @override
  Future<String?> separate(String expenseId) async {
    if (separated is Error || separated is Exception) throw separated!;
    return separated as String?;
  }
}

/// The wallets this device knows.
final storedTestWallets = StateProvider<List<WalletEntity>>((ref) => const []);

WalletEntity testWallet(
  String id,
  String name, {
  String currency = 'CAD',
  int balanceCents = 125050,
  bool hasProviderBalance = true,
  String? linkedBankAccountId,
  String? householdId,
}) => WalletEntity(
  id: id,
  userId: 'owner',
  householdId: householdId,
  name: name,
  icon: 'bank',
  color: '#336699',
  currency: currency,
  openingBalanceCents: 0,
  goalAmountCents: null,
  isDefault: false,
  isSystem: false,
  isArchived: false,
  currentBalanceCents: balanceCents,
  hasProviderBalance: hasProviderBalance,
  linkedBankAccountId: linkedBankAccountId,
);

Future<void> pumpBankScreen(
  WidgetTester tester,
  Widget child, {
  required FakeBankPaymentQuestions questions,
  FakeConsent? consent,
  List<WalletEntity> wallets = const [],
  List<Override> overrides = const [],
  Locale locale = const Locale('en'),
  Size size = const Size(390, 844),
  double textScale = 1,
  ThemeData? theme,
  bool settle = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final created = DateTime.utc(2026);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appPreferredTimezoneProvider.overrideWithValue(null),
        authProvider.overrideWith(_Auth.new),
        sharedPreferencesProvider.overrideWithValue(preferences),
        supabaseClientProvider.overrideWithValue(
          SupabaseClient(
            'http://localhost',
            'fixture',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          ),
        ),
        aiProcessingConsentRepositoryProvider.overrideWithValue(
          consent ?? FakeConsent(),
        ),
        aiConsentSavingDelayProvider.overrideWithValue(() async {}),
        preloadedUserHouseholdsProvider('owner').overrideWith(
          (ref) => [
            Household(
              id: 'space_1',
              name: 'Casa Müller',
              ownerId: 'owner',
              currency: 'EUR',
              createdAt: created,
              updatedAt: created,
            ),
          ],
        ),
        storedTestWallets.overrideWith((ref) => wallets),
        transferWalletCatalogProvider.overrideWith(
          (ref, householdId) => [
            for (final wallet in ref.watch(storedTestWallets))
              if (wallet.householdId == householdId) wallet,
          ],
        ),
        bankPaymentQuestionsProvider.overrideWith(() => questions),
        ...overrides,
      ],
      child: MaterialApp(
        locale: locale,
        theme: theme ?? AppTheme.lightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: child,
      ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
}

/// The width every language must fit, with the largest text of the system.
const smallPhone = Size(320, 568);
