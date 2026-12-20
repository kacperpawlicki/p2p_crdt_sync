/// Runs Bluetooth operations one after another, because Android cannot run
/// two at once.
final class OperationQueue {
  final Duration _timeout;
  Future<void> _last = Future.value();

  /// The phone may never report the end of an operation, so each one fails
  /// after [timeout].
  OperationQueue({Duration timeout = const Duration(seconds: 10)})
    : _timeout = timeout;

  Future<T> run<T>(Future<T> Function() operation) {
    final result = _last.then((_) => operation().timeout(_timeout));
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }
}
