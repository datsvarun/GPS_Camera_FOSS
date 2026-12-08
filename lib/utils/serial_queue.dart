import 'dart:async';

/// Runs async operations one at a time, in the order they were submitted.
///
/// Intended for guarding a read-modify-write resource (e.g. a JSON index
/// file) where two overlapping operations could otherwise read the same
/// state and clobber each other's write. Callers submit work via [run]; each
/// call chains onto a single internal tail future, so operation N+1 never
/// starts until operation N has finished — whether it succeeded or threw.
///
/// A throwing operation only fails its own caller. It can never poison the
/// queue: the internal chain always advances past a failure so later
/// operations still run.
///
/// This class has no platform dependencies, so it can be unit-tested in
/// isolation from anything that needs `getApplicationDocumentsDirectory()`
/// or other platform channels.
class SerialQueue {
  Future<void> _tail = Future<void>.value();

  /// Schedules [operation] to run after every previously submitted operation
  /// has finished, and returns a future that completes with its result (or
  /// error).
  Future<T> run<T>(Future<T> Function() operation) {
    // Snapshot the current tail synchronously (no `await` above this line),
    // so concurrent callers still see a strictly ordered chain of tails
    // rather than racing to read/replace the same field.
    final previous = _tail;
    final result = previous.then((_) => operation());

    // Advance the tail past this operation regardless of outcome, so a
    // failure here never blocks operations queued after it.
    _tail = result.then((_) {}, onError: (_) {});

    return result;
  }
}
