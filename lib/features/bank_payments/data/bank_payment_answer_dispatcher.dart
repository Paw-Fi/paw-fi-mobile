import 'package:moneko/core/sync/sync_coordinator.dart';
import 'package:moneko/features/bank_payments/domain/bank_payment_questions.dart';
import 'package:moneko/features/pockets/data/pocket_month_mutation_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Sends a queued answer. Only what the server refuses for good ends it: the
/// payment is gone or no longer fits, or its Space is closed to the user.
Future<void> dispatchBankPaymentAnswer(
  SupabaseClient client,
  BankPaymentAnswer answer,
) async {
  final (:function, :params) = answer.request;
  try {
    await client.rpc<Object?>(function, params: params);
  } on PostgrestException catch (error) {
    if (error.code == 'P0002' || isTerminalPocketDatabaseError(error)) {
      throw NonRetryableLocalMutationException(error.message);
    }
    rethrow;
  }
}
