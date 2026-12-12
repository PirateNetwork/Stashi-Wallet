import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/security/mobile_app_lock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.pirate.wallet/security');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late MobileAppLock monitor;
  late bool authenticated;
  late bool foreground;
  late int locks;
  late MobileLockReason lockReason;
  Future<Object?> Function(MethodCall) query = (_) async => {
    'locked': false,
    'pending': false,
  };
  Future<void> Function()? cleanup;

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  Future<void> nativeDeviceLock() async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('deviceLocked')),
      null,
    );
  }

  setUp(() {
    authenticated = true;
    foreground = false;
    locks = 0;
    cleanup = null;
    query = (_) async => {'locked': false, 'pending': false};
    messenger.setMockMethodCallHandler(channel, (call) {
      expect(call.method, 'getDeviceLockState');
      return query(call);
    });
    monitor = MobileAppLock(
      channel: channel,
      lockApp: (reason) async {
        lockReason = reason;
        authenticated = false;
        locks++;
        await cleanup?.call();
      },
      setForeground: (value) => foreground = value,
    );
  });

  tearDown(() {
    monitor.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'hidden and paused revoke access immediately once per departure',
    () async {
      monitor.initialize(AppLifecycleState.resumed);
      await settle();
      expect(monitor.obscured, isFalse);
      expect(foreground, isTrue);

      monitor.handleLifecycle(AppLifecycleState.hidden);
      expect(authenticated, isFalse);
      expect(foreground, isFalse);
      expect(monitor.obscured, isTrue);
      monitor.handleLifecycle(AppLifecycleState.paused);
      await settle();
      expect(locks, 1);
      expect(lockReason, MobileLockReason.background);

      monitor.handleLifecycle(AppLifecycleState.resumed);
      await settle();
      expect(monitor.obscured, isFalse);
      expect(authenticated, isFalse);
    },
  );

  test('paused also locks when hidden was not delivered', () async {
    monitor.initialize(AppLifecycleState.resumed);
    await settle();
    monitor.handleLifecycle(AppLifecycleState.paused);

    expect(authenticated, isFalse);
    expect(monitor.obscured, isTrue);
    expect(foreground, isFalse);
    expect(locks, 1);
  });

  test('inactive biometric prompt keeps the active session', () async {
    var stateChecks = 0;
    query = (_) async {
      stateChecks++;
      return {'locked': false, 'pending': false};
    };
    monitor.initialize(AppLifecycleState.resumed);
    await settle();
    monitor.handleLifecycle(AppLifecycleState.inactive);
    monitor.handleLifecycle(AppLifecycleState.resumed);
    await settle();

    expect(authenticated, isTrue);
    expect(foreground, isTrue);
    expect(monitor.obscured, isFalse);
    expect(locks, 0);
    expect(stateChecks, 1);
  });

  test(
    'native screen lock revokes the session without a lifecycle event',
    () async {
      monitor.initialize(AppLifecycleState.resumed);
      await settle();
      await nativeDeviceLock();

      expect(authenticated, isFalse);
      expect(foreground, isFalse);
      expect(monitor.obscured, isTrue);
      expect(locks, 1);
      expect(lockReason, MobileLockReason.nativeNotification);
    },
  );

  test(
    'a missed native lock is consumed before the resumed app is revealed',
    () async {
      final cleanupGate = Completer<void>();
      query = (_) async => {'locked': false, 'pending': true};
      cleanup = () => cleanupGate.future;
      monitor.initialize(AppLifecycleState.resumed);
      await settle();

      expect(authenticated, isFalse);
      expect(monitor.obscured, isTrue);
      expect(foreground, isFalse);
      expect(locks, 1);
      expect(lockReason, MobileLockReason.pendingLock);
      cleanupGate.complete();
      await settle();

      expect(monitor.obscured, isFalse);
      expect(foreground, isTrue);
      expect(authenticated, isFalse);
    },
  );

  test(
    'a physically locked device remains covered after its state check',
    () async {
      query = (_) async => {'locked': true, 'pending': false};
      monitor.initialize(AppLifecycleState.resumed);
      await settle();

      expect(authenticated, isFalse);
      expect(monitor.obscured, isTrue);
      expect(foreground, isFalse);
      expect(locks, 1);
      expect(lockReason, MobileLockReason.deviceLocked);
    },
  );

  test(
    'a late unlocked state cannot undo a newer native screen lock',
    () async {
      monitor.initialize(AppLifecycleState.resumed);
      await settle();
      monitor.handleLifecycle(AppLifecycleState.paused);
      final stateCheck = Completer<Object?>();
      query = (_) => stateCheck.future;
      monitor.handleLifecycle(AppLifecycleState.resumed);
      await settle();
      await nativeDeviceLock();
      stateCheck.complete({'locked': false, 'pending': false});
      await settle();

      expect(authenticated, isFalse);
      expect(monitor.obscured, isTrue);
      expect(foreground, isFalse);
      expect(locks, 2);
    },
  );

  test('a failed native state check locks and keeps the app covered', () async {
    query = (_) async => throw PlatformException(code: 'unavailable');
    monitor.initialize(AppLifecycleState.resumed);
    await settle();

    expect(authenticated, isFalse);
    expect(monitor.obscured, isTrue);
    expect(foreground, isFalse);
    expect(locks, 1);
    expect(lockReason, MobileLockReason.checkFailed);

    query = (_) async => {'locked': false, 'pending': false};
    monitor.handleLifecycle(AppLifecycleState.resumed);
    await settle();
    expect(monitor.obscured, isFalse);
    expect(foreground, isTrue);
    expect(authenticated, isFalse);
  });

  test(
    'an unavailable initial device state cannot expose an existing session',
    () async {
      query = (_) async => null;
      monitor.initialize(AppLifecycleState.resumed);
      await settle();

      expect(authenticated, isFalse);
      expect(monitor.obscured, isTrue);
      expect(foreground, isFalse);
      expect(locks, 1);
      expect(lockReason, MobileLockReason.checkFailed);
    },
  );
}
