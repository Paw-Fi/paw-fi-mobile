/// Performance monitoring to track slow operations
class PerformanceMonitor {
  static final Map<String, _OperationTracker> _activeOperations = {};

  /// Start tracking an operation
  static void startOperation(String operationName, {String? details}) {
    _activeOperations[operationName] = _OperationTracker(
      name: operationName,
      details: details,
      startTime: DateTime.now(),
    );
  }

  /// Complete tracking an operation
  static void endOperation(String operationName, {bool success = true}) {
    _activeOperations.remove(operationName);
  }

  /// Clear all tracked operations (use on app reset)
  static void reset() {
    _activeOperations.clear();
  }
}

class _OperationTracker {
  final String name;
  final String? details;
  final DateTime startTime;

  _OperationTracker({
    required this.name,
    this.details,
    required this.startTime,
  });
}

/// Extension to add performance tracking to async operations
extension FuturePerformanceTracking<T> on Future<T> {
  Future<T> trackPerformance(String operationName, {String? details}) async {
    PerformanceMonitor.startOperation(operationName, details: details);
    try {
      final result = await this;
      PerformanceMonitor.endOperation(operationName, success: true);
      return result;
    } catch (e) {
      PerformanceMonitor.endOperation(operationName, success: false);
      rethrow;
    }
  }
}
