import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final supportTicketServiceProvider = Provider<SupportTicketService>((ref) {
  final client = Supabase.instance.client;
  return SupportTicketService(client);
});

class SupportTicketService {
  SupportTicketService(this._supabase);

  final SupabaseClient _supabase;

  Future<SupportTicketSubmissionResult> submitTicket({
    required SupportTicketType type,
    required String message,
    Map<String, dynamic>? diagnostics,
    Map<String, dynamic>? metadata,
    List<SupportTicketAttachment> attachments = const [],
    String? appVersion,
    String? platform,
    String source = 'mobile',
    String? expectedActorId,
  }) async {
    final session = _supabase.auth.currentSession;
    if (expectedActorId != null &&
        (expectedActorId.isEmpty || session?.user.id != expectedActorId)) {
      throw SupportTicketException('The original account must be signed in.');
    }
    final payload = <String, dynamic>{
      'type': type.value,
      'message': message.trim(),
      'diagnostics': diagnostics,
      'metadata': metadata ?? <String, dynamic>{},
      'appVersion': appVersion,
      'platform': platform,
      'source': source,
      if (attachments.isNotEmpty)
        'attachments': attachments
            .map(
              (attachment) => <String, dynamic>{
                'base64': attachment.base64,
                if (attachment.fileName != null)
                  'fileName': attachment.fileName,
                if (attachment.contentType != null)
                  'contentType': attachment.contentType,
              },
            )
            .toList(),
    }..removeWhere((key, value) => value == null);

    FunctionResponse response;
    try {
      response = await _supabase.functions.invoke(
        'support-ticket-create',
        body: payload,
        headers: expectedActorId == null
            ? null
            : {'Authorization': 'Bearer ${session!.accessToken}'},
      );
    } on FunctionException catch (error) {
      // functions_client throws for non-2xx replies. A refusal (4xx) carries
      // the server's reason; other failures keep the caller's generic text.
      if (error.status >= 500) rethrow;
      response = FunctionResponse(data: error.details, status: error.status);
    }

    final data = response.data;
    if (response.status != 200 ||
        data is! Map<String, dynamic> ||
        data['success'] != true ||
        data['ticketId'] is! String ||
        (data['ticketId'] as String).trim().isEmpty) {
      final message = data is Map<String, dynamic> && data['error'] is String
          ? data['error'] as String
          : 'Failed to submit support ticket';
      throw SupportTicketException(message);
    }

    return SupportTicketSubmissionResult(
      success: data['success'] == true,
      ticketId: data['ticketId'] as String?,
      status: data['status'] as String?,
    );
  }
}

class SupportTicketAttachment {
  const SupportTicketAttachment({
    required this.base64,
    this.fileName,
    this.contentType,
  });

  final String base64;
  final String? fileName;
  final String? contentType;
}

class SupportTicketSubmissionResult {
  const SupportTicketSubmissionResult({
    required this.success,
    this.ticketId,
    this.status,
  });

  final bool success;
  final String? ticketId;
  final String? status;
}

class SupportTicketException implements Exception {
  SupportTicketException(this.message);

  final String message;

  @override
  String toString() => 'SupportTicketException: $message';
}

enum SupportTicketType {
  bug('bug'),
  feedback('feedback'),
  featureRequest('feature_request'),
  other('other');

  const SupportTicketType(this.value);

  final String value;
}
