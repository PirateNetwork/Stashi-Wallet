import 'dart:async';

/// Stops network sessions owned outside the Rust transport before replacing it.
///
/// A participant must finish closing its sockets (including pending startup),
/// or fail the change. Closing a Dart client alone is not sufficient for a
/// separately running process. New sessions must check [isChanging] before
/// starting or sending work.
class TransportChangeBarrier {
  final _participants = <Future<void> Function(), Future<void> Function()>{};
  Future<void>? _shutdown;
  final _changes = StreamController<void>.broadcast(sync: true);
  Future<void> _previousChange = Future<void>.value();
  bool _isChanging = false;

  bool get isChanging => _isChanging || _shutdown != null;
  Stream<void> get changes => _changes.stream;

  void Function() register(
    Future<void> Function() stop, {
    Future<void> Function()? shutdown,
  }) {
    _participants[stop] = shutdown ?? stop;
    return () => _participants.remove(stop);
  }

  /// Disposed providers stay registered until their child processes exit.
  /// Include them even if their replacements have already been created.
  Future<void> shutdown() {
    final existing = _shutdown;
    if (existing != null) return existing;
    final participants = _participants.values.toList();
    return _shutdown = Future<void>.microtask(() async {
      _changes.add(null);
      await Future.wait(participants.map(Future<void>.sync));
    });
  }

  Future<T> run<T>(Future<T> Function() apply) async {
    final previous = _previousChange;
    final completed = Completer<void>();
    _previousChange = completed.future;
    await previous;
    if (_shutdown != null) {
      completed.complete();
      throw StateError('Cannot change transport during shutdown.');
    }
    _isChanging = true;
    // Snapshot before notifying providers: invalidation may unregister the
    // existing session, but its shutdown still belongs to this change.
    final participants = _participants.keys.toList();
    _changes.add(null);
    try {
      await Future.wait(participants.map(Future<void>.sync));
      if (_shutdown != null) {
        throw StateError('Cannot change transport during shutdown.');
      }
      return await apply();
    } finally {
      _isChanging = false;
      _changes.add(null);
      completed.complete();
    }
  }
}

final transportChangeBarrier = TransportChangeBarrier();
