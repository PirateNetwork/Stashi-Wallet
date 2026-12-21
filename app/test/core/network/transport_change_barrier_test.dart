import 'dart:async';

import 'package:pirate_wallet/core/network/transport_change_barrier.dart';
import 'package:test/test.dart';

void main() {
  test(
    'exit drains retiring and current sessions without reopening the network',
    () async {
      final barrier = TransportChangeBarrier();
      final retired = Completer<void>();
      final calls = <String>[];
      final unregister = barrier.register(() => retired.future);
      barrier.register(
        () async => calls.add('stop'),
        shutdown: () async => calls.add('shutdown'),
      );
      final closing = barrier.shutdown().then((_) => calls.add('exit'));
      expect(barrier.isChanging, isTrue);
      unregister();
      await Future<void>.delayed(Duration.zero);
      expect(calls, ['shutdown']);
      retired.complete();
      await closing;
      await barrier.shutdown();
      await expectLater(
        barrier.run(() async => calls.add('apply')),
        throwsStateError,
      );
      expect(calls, ['shutdown', 'exit']);
      expect(barrier.isChanging, isTrue);
    },
  );

  test('waits for owned sessions to stop before applying transport', () async {
    final barrier = TransportChangeBarrier();
    final stopping = Completer<void>();
    final events = <String>[];
    barrier.register(() async {
      events.add('stop');
      await stopping.future;
      events.add('stopped');
    });
    final change = barrier.run(() async => events.add('apply'));
    await Future<void>.delayed(Duration.zero);
    expect(barrier.isChanging, isTrue);
    expect(events, ['stop']);
    stopping.complete();
    await change;
    expect(events, ['stop', 'stopped', 'apply']);
    expect(barrier.isChanging, isFalse);
  });

  test('a failed stop leaves the native transport untouched', () async {
    final barrier = TransportChangeBarrier();
    var applied = false;
    barrier.register(() async => throw StateError('still running'));
    await expectLater(
      barrier.run(() async => applied = true),
      throwsStateError,
    );
    expect(applied, isFalse);
    expect(barrier.isChanging, isFalse);
  });

  test('still awaits other stops when one participant fails', () async {
    final barrier = TransportChangeBarrier();
    final stopping = Completer<void>();
    var finished = false;
    barrier.register(() => throw StateError('cannot stop'));
    barrier.register(() => stopping.future);
    final change = barrier.run(() async {}).catchError((Object _) {
      finished = true;
    });
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    expect(barrier.isChanging, isTrue);
    stopping.complete();
    await change;
    expect(finished, isTrue);
  });

  test('invalidating a provider cannot omit its existing session', () async {
    final barrier = TransportChangeBarrier();
    var stopped = false;
    final unregister = barrier.register(() async => stopped = true);
    final subscription = barrier.changes.listen((_) => unregister());
    addTearDown(subscription.cancel);
    await barrier.run(() async => expect(stopped, isTrue));
  });

  test('serializes changes and recovers after a failed apply', () async {
    final barrier = TransportChangeBarrier();
    final applying = Completer<void>();
    final events = <String>[];
    final first = barrier.run(() async {
      events.add('first');
      await applying.future;
      throw StateError('apply failed');
    });
    final checkedFirst = expectLater(first, throwsStateError);
    final second = barrier.run(() async => events.add('second'));
    await Future<void>.delayed(Duration.zero);
    expect(events, ['first']);
    applying.complete();
    await checkedFirst;
    await second;
    expect(events, ['first', 'second']);
    expect(barrier.isChanging, isFalse);
  });
}
