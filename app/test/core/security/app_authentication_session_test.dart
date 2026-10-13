import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/security/app_authentication_session.dart';

void main() {
  test('a password result arriving after a lock cannot reopen the app', () async {
    final session = AppAuthenticationSession();
    final passwordCheck = Completer<void>();
    var backendUnlocked = true;
    var uiUnlocked = false;
    final authentication = session
        .authenticate(session.beginAuthentication(), () async {
          await passwordCheck.future;
          backendUnlocked = true;
        })
        .then((_) => uiUnlocked = true);
    final interrupted = expectLater(
      authentication,
      throwsA(isA<AppAuthenticationInterrupted>()),
    );
    await Future<void>.delayed(Duration.zero);

    final cleanup = session.lock(() async => backendUnlocked = false);
    // Existing signing credentials are revoked without waiting for the prompt.
    expect(backendUnlocked, isFalse);
    passwordCheck.complete();
    await interrupted;
    await cleanup;

    expect(uiUnlocked, isFalse);
    expect(backendUnlocked, isFalse);
  });

  test('fresh authentication waits for previous lock cleanup', () async {
    final session = AppAuthenticationSession();
    final previousUnlock = Completer<void>();
    final cleanupGate = Completer<void>();
    final calls = <String>[];
    final previousAuthentication = session.authenticate(
      session.beginAuthentication(),
      () async {
        calls.add('previous authentication started');
        await previousUnlock.future;
        calls.add('previous credentials unlocked');
      },
    );
    final interrupted = expectLater(
      previousAuthentication,
      throwsA(isA<AppAuthenticationInterrupted>()),
    );
    await Future<void>.delayed(Duration.zero);
    var cleanupCalls = 0;
    final cleanup = session.lock(() async {
      cleanupCalls++;
      calls.add('cleanup $cleanupCalls started');
      if (cleanupCalls == 2) await cleanupGate.future;
      calls.add('cleanup $cleanupCalls finished');
    });
    final authentication = session.authenticate(
      session.beginAuthentication(),
      () async => calls.add('fresh credentials unlocked'),
    );
    await Future<void>.delayed(Duration.zero);

    expect(calls, [
      'previous authentication started',
      'cleanup 1 started',
      'cleanup 1 finished',
    ]);
    previousUnlock.complete();
    await interrupted;
    await Future<void>.delayed(Duration.zero);
    expect(calls.last, 'cleanup 2 started');
    expect(calls, isNot(contains('fresh credentials unlocked')));
    cleanupGate.complete();
    await cleanup;
    await authentication;

    expect(calls, [
      'previous authentication started',
      'cleanup 1 started',
      'cleanup 1 finished',
      'previous credentials unlocked',
      'cleanup 2 started',
      'cleanup 2 finished',
      'fresh credentials unlocked',
    ]);
  });

  test(
    'background authentication never reaches the credential backend',
    () async {
      final session = AppAuthenticationSession();
      final generation = session.beginAuthentication();
      session.foreground = false;
      var backendCalls = 0;

      expect(
        session.beginAuthentication,
        throwsA(isA<AppAuthenticationInterrupted>()),
      );
      await expectLater(
        session.authenticate(generation, () async => backendCalls++),
        throwsA(isA<AppAuthenticationInterrupted>()),
      );
      expect(backendCalls, 0);

      session.foreground = true;
      await session.authenticate(session.beginAuthentication(), () async {
        backendCalls++;
      });
      expect(backendCalls, 1);
    },
  );

  test(
    'failed cleanup does not prevent a later valid authentication',
    () async {
      final session = AppAuthenticationSession();
      final cleanup = session.lock(
        () async => throw StateError('cleanup failed'),
      );
      await expectLater(cleanup, throwsStateError);

      final authenticated = await session.authenticate(
        session.beginAuthentication(),
        () async => true,
      );
      expect(authenticated, isTrue);
    },
  );
}
