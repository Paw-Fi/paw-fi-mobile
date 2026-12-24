import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:moneko/core/local_data/moneko_database.dart';

class AiInputCapture {
  AiInputCapture(this.mutation)
      : payload =
            Map<String, dynamic>.from(jsonDecode(mutation.payloadJson) as Map);

  final LocalMutationOutboxData mutation;
  final Map<String, dynamic> payload;
  String get id => mutation.entityId;
  String get userId => payload['userId'] as String;
  Map<String, dynamic> get body =>
      Map<String, dynamic>.from(payload['body'] as Map);
  Map<String, dynamic>? get readyResponse => payload['readyResponse'] is Map
      ? Map<String, dynamic>.from(payload['readyResponse'] as Map)
      : null;
  /// The analyzed document rows that wait for their user to choose a currency.
  List<int>? get currencyRows => payload['currencyRows'] is List
      ? List<int>.from(payload['currencyRows'] as List)
      : null;

  /// Waits for an answer only its user can give.
  bool get needsAnswer =>
      payload['question'] != null ||
      payload['clockIssue'] != null ||
      currencyRows != null;
  bool get canResumeOffline =>
      payload['readyResponse'] is Map ||
      payload['requiresAnalysisRetry'] == true ||
      payload['analysisError'] is String ||
      payload['question'] != null;
  String transactionId(int index) =>
      payload['captureVersion'] == 1 ? 'optimistic_${id}_$index' : '$id-$index';
  List<String> get completedDestinations =>
      List<String>.from(payload['completedDestinations'] ?? []);

  /// The destinations its entries were written for. One that a financial
  /// reset cleared first counts as completed, yet nothing was written for it.
  List<String> get savedDestinations {
    final cleared = payload[aiInputClearedDestinationsKey] as List? ?? const [];
    return [
      for (final key in completedDestinations)
        if (!cleared.contains(key)) key,
    ];
  }

  DateTime get capturedAt =>
      DateTime.tryParse(payload['capturedAt']?.toString() ?? '') ??
      mutation.createdAt;
}

class AiInputCaptureRepository {
  AiInputCaptureRepository(this.database, {required this.directory});

  final MonekoDatabase database;
  final Future<Directory> Function() directory;

  Future<AiInputCapture> capture({
    required String userId,
    required Map<String, dynamic> body,
    required Map<String, dynamic> target,
    String? preferredTimezone,
    DateTime? capturedAt,
    bool isOnboarding = false,
  }) async {
    if (userId.isEmpty || body['userId'] != userId) {
      throw ArgumentError('AI capture requires its authenticated owner');
    }
    final random = Random.secure();
    final id =
        'ai_input_${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
    final root = await directory();
    final folder = Directory('${root.path}/$id');
    await folder.create(recursive: true);
    var persisted = false;
    try {
      final storedBody = Map<String, dynamic>.from(body);
      final payload = <String, dynamic>{
        'captureVersion': 1,
        'userId': userId,
        'capturedAt': (capturedAt ?? DateTime.now()).toUtc().toIso8601String(),
        'preferredTimezone': preferredTimezone,
        'isOnboarding': isOnboarding,
        'target': Map<String, dynamic>.from(target),
        'body': storedBody,
      };
      for (final kind in ['image', 'audio']) {
        if (storedBody[kind] is! Map) continue;
        final media = Map<String, dynamic>.from(storedBody.remove(kind) as Map);
        final path = await _writeMedia(folder, kind, media.remove('data'));
        payload[kind == 'image' ? 'localImagePath' : 'localAudioPath'] = path;
        payload['${kind}ContentType'] = media['contentType'];
      }
      if (storedBody['attachments'] is List) {
        final attachments = <Map<String, dynamic>>[];
        for (final item in storedBody.remove('attachments') as List) {
          if (item is! Map) throw const FormatException('Invalid attachment');
          final attachment = Map<String, dynamic>.from(item);
          attachment['localPath'] = await _writeMedia(folder,
              'attachment_${attachments.length}', attachment.remove('data'));
          attachments.add(attachment);
        }
        payload['localAttachments'] = attachments;
      }
      final mutation = await database.enqueueAiInput(
          clientMutationId: 'mobile:$id', entityId: id, payload: payload);
      persisted = true;
      return AiInputCapture(mutation);
    } catch (_) {
      if (!persisted && await folder.exists()) {
        await folder.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<String> _writeMedia(
      Directory folder, String name, dynamic data) async {
    if (data is! String || data.isEmpty) {
      throw const FormatException('Missing AI media bytes');
    }
    final bytes = base64Decode(data);
    if (bytes.isEmpty) throw const FormatException('Empty AI media');
    final temporary = File('${folder.path}/$name.part');
    await temporary.writeAsBytes(bytes, flush: true);
    return (await temporary.rename('${folder.path}/$name.bin')).path;
  }

  Future<List<AiInputCapture>> pending(String userId) async =>
      (await database.getPendingAiInputs(userId))
          .map(AiInputCapture.new)
          .toList(growable: false);

  Stream<List<AiInputCapture>> watchPending(String userId) =>
      Stream<List<AiInputCapture>>.multi((controller) {
        var disposed = false;
        var refreshing = false;
        var refreshAgain = false;
        Future<void> refresh() async {
          if (refreshing) {
            refreshAgain = true;
            return;
          }
          refreshing = true;
          do {
            refreshAgain = false;
            try {
              final captures = await pending(userId);
              if (!disposed) controller.add(captures);
            } catch (error, stack) {
              if (!disposed) controller.addError(error, stack);
            }
          } while (refreshAgain && !disposed);
          refreshing = false;
        }

        final subscription =
            database.aiInputChanges.listen((_) => unawaited(refresh()));
        controller.onCancel = () async {
          disposed = true;
          await subscription.cancel();
        };
        unawaited(refresh());
      });

  Future<AiInputCapture> hold(AiInputCapture capture) async {
    if (!await database.holdAiInputForForeground(capture.mutation)) {
      throw StateError('AI capture changed before processing');
    }
    return capture;
  }

  Future<AiInputCapture> checkpoint(
      AiInputCapture capture, Map<String, dynamic> changes) async {
    final next = {...capture.payload, ...changes};
    if (!await database.checkpointAiInput(
        clientMutationId: capture.mutation.clientMutationId,
        expectedPayloadJson: capture.mutation.payloadJson,
        payload: next)) {
      throw StateError('AI capture changed during processing');
    }
    return (await pending(capture.userId))
        .firstWhere((item) => item.id == capture.id);
  }

  Future<void> cancel(AiInputCapture capture) async {
    if (!await database.cancelAiInput(capture.mutation)) {
      throw StateError('AI capture changed before cancellation');
    }
    try {
      await removeMaterializedMedia(capture);
    } catch (error, stack) {
      // Cleanup failure must not turn a committed cancellation into a retry.
      developer.log('Could not clean cancelled AI capture media',
          name: 'AiInputCaptureRepository', error: error, stackTrace: stack);
    }
  }

  /// Whether [capture] was discarded: its source row is cancelled.
  Future<bool> isCancelled(AiInputCapture capture) =>
      database.isAiInputCancelled(capture.mutation.clientMutationId);

  Future<Map<String, dynamic>> requestBody(AiInputCapture capture) async {
    final body = capture.body;
    for (final kind in ['image', 'audio']) {
      final path = capture
          .payload[kind == 'image' ? 'localImagePath' : 'localAudioPath'];
      if (path is! String || path.isEmpty) continue;
      body[kind] = {
        'data': base64Encode(await File(path).readAsBytes()),
        'contentType': capture.payload['${kind}ContentType'] ??
            (kind == 'image' ? 'image/jpeg' : 'audio/mpeg'),
      };
    }
    if (capture.payload['localAttachments'] is List) {
      body['attachments'] = await Future.wait(
          (capture.payload['localAttachments'] as List).map((raw) async {
        final item = Map<String, dynamic>.from(raw as Map);
        final path = item.remove('localPath') as String;
        return {...item, 'data': base64Encode(await File(path).readAsBytes())};
      }));
    }
    return body;
  }

  Future<void> removeMaterializedMedia(AiInputCapture capture) async {
    if ((await pending(capture.userId)).any((item) => item.id == capture.id)) {
      return;
    }
    // Only this repository's own capture directory can be removed here.
    final root = await directory();
    if (!RegExp(r'^ai_input_[a-f0-9]{32}$').hasMatch(capture.id)) {
      return;
    }
    final folder = Directory('${root.path}/${capture.id}');
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}

/// Serializes AI capture processing. A capture runs at most once until the
/// next [wake] (app resume, connectivity recovery, explicit open), except a
/// capture held because its request could not connect: that one is retried
/// with backoff ([retryDelay]) so it cannot wait indefinitely while the app
/// stays in the foreground. Retries reuse the capture, so its transaction ids
/// and idempotency keys stay the same and a retried save is a replay.
class AiInputResumeController {
  AiInputResumeController({this.onRetryDue, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// Called when a held capture may be retried.
  final void Function()? onRetryDue;
  final DateTime Function() _now;
  String? _activeId;
  final _attempted = <String>{};
  final _connectionHolds = <String, int>{};
  final _retryAt = <String, DateTime>{};
  // Captures this controller has handled or restored: a persisted wait is
  // restored at most once, so it never undoes a later [wake].
  final _known = <String>{};
  // Captures being removed, or removed: they must not start a run.
  final _discarding = <String>{};
  Timer? _retryTimer;
  bool _disposed = false;
  bool get isDisposed => _disposed;
  bool get isActive => _activeId != null;
  String? get activeId => _activeId;

  /// 30 s after the first hold, doubling, at most 15 minutes.
  static Duration retryDelay(int holds) =>
      Duration(seconds: min(30 * (1 << min(holds - 1, 5)), 15 * 60));

  bool tryStart(String id) {
    if (_disposed ||
        _activeId != null ||
        _attempted.contains(id) ||
        _discarding.contains(id)) {
      return false;
    }
    _known.add(id);
    final retryAt = _retryAt[id];
    if (retryAt != null && _now().isBefore(retryAt)) return false;
    _activeId = id;
    return true;
  }

  /// When [id] may be retried automatically, while it waits.
  DateTime? retryAt(String id) => _retryAt[id];

  /// How many times [id] has waited in a row; sets its next delay.
  int connectionHolds(String id) => _connectionHolds[id] ?? 0;

  /// Restores a wait persisted with the capture so an app restart does not
  /// retry it at once. Only for a capture this controller has not handled.
  void restoreRetry(String id, {required DateTime at, required int holds}) {
    if (_disposed || !_known.add(id) || !at.isAfter(_now())) return;
    _connectionHolds[id] = max(holds, 1);
    _retryAt[id] = at;
    _scheduleRetry();
  }

  /// [waitingForConnection]: the capture was held because its request could
  /// not connect, so it is retried after a delay instead of after a wake.
  void finish(String id, {bool waitingForConnection = false}) {
    if (_activeId != id) return;
    _activeId = null;
    if (waitingForConnection) {
      final holds = (_connectionHolds[id] ?? 0) + 1;
      _connectionHolds[id] = holds;
      _retryAt[id] = _now().add(retryDelay(holds));
      _scheduleRetry();
    } else {
      _attempted.add(id);
      _connectionHolds.remove(id);
      _retryAt.remove(id);
    }
  }

  /// Reserves [id] for removal so no run starts it meanwhile. False while it
  /// is being analysed: then there is nothing to remove.
  bool claimForDiscard(String id) {
    if (_activeId == id) return false;
    _discarding.add(id);
    return true;
  }

  /// [id] was not removed after all: it may run again.
  void releaseDiscard(String id) => _discarding.remove(id);

  /// Drops everything kept for [id] (its wait and timer): it was discarded,
  /// and stays reserved so it never starts again.
  void forget(String id) {
    _attempted.remove(id);
    _connectionHolds.remove(id);
    if (_retryAt.remove(id) != null) _scheduleRetry();
  }

  void wake() {
    _attempted.clear();
    _connectionHolds.clear();
    _retryAt.clear();
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    if (_disposed || onRetryDue == null) return;
    final now = _now();
    DateTime? next;
    for (final at in _retryAt.values) {
      if (at.isAfter(now) && (next == null || at.isBefore(next))) next = at;
    }
    if (next == null) return;
    _retryTimer = Timer(next.difference(now), () {
      _retryTimer = null;
      if (_disposed) return;
      onRetryDue!();
      _scheduleRetry();
    });
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _retryTimer = null;
  }
}
