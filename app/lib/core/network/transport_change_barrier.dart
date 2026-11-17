import 'dart:async';

/// Stops network sessions owned outside the Rust transport before replacing it.
///
/// A participant must finish closing its sockets (including pending startup),
/// or fail the change. Closing a Dart client alone is not sufficient for a
/// separately running process. New sessions must check [isChanging] before
/// starting or sending work.
class TransportChangeBarrier {
  final _participants = <Future<void> Function()>{};
  final _changes = StreamController<void>.broadcast(sync: true);
  Future<void> _previousChange = Future<void>.value();
  bool _isChanging = false;

  bool get isChanging => _isChanging;
  Stream<void> get changes => _changes.stream;

  void Function() register(Future<void> Function() stop) {
    _participants.add(stop);
    return () => _participants.remove(stop);
  }

  Future<T> run<T>(Future<T> Function() apply) async {
    final previous = _previousChange;
    final completed = Completer<void>();
    _previousChange = completed.future;
    await previous;
    _isChanging = true;
    // Snapshot before notifying providers: invalidation may unregister the
    // existing session, but its shutdown still belongs to this change.
    final participants = _participants.toList();
    _changes.add(null);
    try {
      await Future.wait(participants.map(Future<void>.sync));
      return await apply();
    } finally {
      _isChanging = false;
      _changes.add(null);
      completed.complete();
    }
  }
}

final transportChangeBarrier = TransportChangeBarrier();
