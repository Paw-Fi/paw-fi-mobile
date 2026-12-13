import 'package:flutter/widgets.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moneko/features/subscription/presentation/mobile_stripe_checkout.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _MockFunctionsClient extends Mock implements FunctionsClient {}

class _MockSession extends Mock implements Session {}

void main() {
  setUpAll(() => dotenv.testLoad());

  // create-checkout-session refuses with 4xx and a reason, which
  // functions_client raises as FunctionException.
  testWidgets('a refused checkout reads as the server reason', (tester) async {
    final client = _MockSupabaseClient();
    final auth = _MockGoTrueClient();
    final functions = _MockFunctionsClient();
    when(() => client.auth).thenReturn(auth);
    when(() => auth.currentSession).thenReturn(_MockSession());
    when(() => client.functions).thenReturn(functions);
    when(
      () =>
          functions.invoke('create-checkout-session', body: any(named: 'body')),
    ).thenThrow(
      const FunctionException(
        status: 409,
        details: {
          'error': 'You already have Lifetime access.',
          'code': 'LIFETIME_ALREADY_OWNED',
        },
        reasonPhrase: 'Conflict',
      ),
    );
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (built) {
          context = built;
          return const SizedBox();
        },
      ),
    );

    await expectLater(
      startMobileStripeCheckout(
        context: context,
        supabaseClient: client,
        plan: 'lifetime',
        noSessionError: 'Sign in again',
        startCheckoutError: 'Could not start checkout',
        noCheckoutUrlError: 'No checkout link',
      ),
      throwsA(
        isA<StripeCheckoutRefusedException>()
            .having((error) => error.code, 'code', 'LIFETIME_ALREADY_OWNED')
            .having(
              (error) => error.toString(),
              'toString',
              'You already have Lifetime access.',
            ),
      ),
    );
  });
}
