/// Invalidates authentication across a lock and orders backend credential changes.
/// Native prompts may complete after the app has gone into the background.
class AppAuthenticationSession {
  int _generation = 0;
  bool foreground = true;
  bool _authenticating = false;
  Future<void> _tail = Future<void>.value();

  int get generation => _generation;

  int beginAuthentication() {
    requireCurrent(_generation);
    return _generation;
  }

  bool isCurrent(int generation) => foreground && generation == _generation;

  void requireCurrent(int generation) {
    if (!isCurrent(generation)) throw const AppAuthenticationInterrupted();
  }

  void invalidate() => _generation++;

  Future<void> lock(Future<void> Function() lockBackend) {
    invalidate();
    // Revoke existing credentials now. If an unlock is in flight, clean up
    // again after its native call returns; fresh auth must wait for that cleanup.
    final unlockInFlight = _authenticating;
    // Observe failures now even if the queued cleanup waits for a slow unlock.
    final immediateLock = Future<void>.sync(lockBackend)..ignore();
    return _enqueue(() async {
      try {
        await immediateLock;
      } finally {
        if (unlockInFlight) await lockBackend();
      }
    });
  }

  Future<T> authenticate<T>(int generation, Future<T> Function() authenticate) {
    return _enqueue(() async {
      requireCurrent(generation);
      _authenticating = true;
      try {
        final result = await authenticate();
        requireCurrent(generation);
        return result;
      } finally {
        _authenticating = false;
      }
    });
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

/// An interrupted authentication is cancellation, not an incorrect password.
class AppAuthenticationInterrupted implements Exception {
  const AppAuthenticationInterrupted();
}
