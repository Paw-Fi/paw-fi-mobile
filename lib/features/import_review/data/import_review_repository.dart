import 'package:moneko/features/import_review/domain/import_review_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Without a token, only the signed-in owner of the review gets in.
abstract interface class ImportReviewRepository {
  Future<ImportReview> inspect({
    required String reviewId,
    required String? token,
  });

  Future<ImportReview> submit({
    required String reviewId,
    required String? token,
    required int version,
    required Map<String, List<String>?> selections,
    String? destinationId,
  });
}

class SupabaseImportReviewRepository implements ImportReviewRepository {
  const SupabaseImportReviewRepository(this._client);

  final SupabaseClient _client;

  @override
  Future<ImportReview> inspect({
    required String reviewId,
    required String? token,
  }) async {
    final response = await _client.functions.invoke(
      'email-import-review-inspect',
      body: {'reviewId': reviewId, if (token != null) 'token': token},
    );
    return ImportReview.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }

  @override
  Future<ImportReview> submit({
    required String reviewId,
    required String? token,
    required int version,
    required Map<String, List<String>?> selections,
    String? destinationId,
  }) async {
    final response = await _client.functions.invoke(
      'email-import-review-submit',
      body: {
        'reviewId': reviewId,
        if (token != null) 'token': token,
        'version': version,
        if (destinationId != null) 'destinationId': destinationId,
        'decisions': selections.entries
            .map(
              (entry) => {
                'itemId': entry.key,
                if (entry.value == null)
                  'decline': true
                else
                  'optionIds': entry.value,
              },
            )
            .toList(growable: false),
      },
    );
    return ImportReview.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}
