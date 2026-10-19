import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/security/screenshot_protection.dart';
import 'package:pirate_wallet/core/security/screenshot_preference_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.pirate.wallet/security');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _MemoryPreferenceStore store;

  setUp(() async {
    store = _MemoryPreferenceStore();
    await ScreenshotProtection.resetForTesting(store: store);
    messenger.setMockMethodCallHandler(channel, (_) async => true);
  });

  tearDown(() async {
    await ScreenshotProtection.resetForTesting();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('nested sensitive screens keep capture blocked', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });

    final first = ScreenshotProtection.protect();
    final second = ScreenshotProtection.protect();
    await Future<void>.delayed(Duration.zero);
    expect(ScreenshotProtection.isProtected, isTrue);
    expect(calls, ['enableScreenshotProtection']);

    first.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(ScreenshotProtection.isProtected, isTrue);
    expect(calls, ['enableScreenshotProtection']);

    second.dispose();
    second.dispose();
    await ScreenshotProtection.disable();
    expect(ScreenshotProtection.isProtected, isFalse);
    expect(calls, [
      'enableScreenshotProtection',
      'disableScreenshotProtection',
    ]);
  });

  test('a late enable cannot leave capture enabled after dispose', () async {
    final enableStarted = Completer<void>();
    final allowEnable = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'enableScreenshotProtection') {
        enableStarted.complete();
        await allowEnable.future;
        return true;
      }
      return true;
    });

    final protection = ScreenshotProtection.protect();
    await enableStarted.future;
    protection.dispose();
    allowEnable.complete();
    await ScreenshotProtection.disable();

    expect(ScreenshotProtection.isProtected, isFalse);
    expect(calls, [
      'enableScreenshotProtection',
      'disableScreenshotProtection',
    ]);
  });

  test('capture is disallowed by default and initialises only once', () async {
    expect(ScreenshotProtection.captureAllowed, isFalse);
    await ScreenshotProtection.initialize();
    await ScreenshotProtection.initialize();
    expect(store.reads, 1);
    expect(ScreenshotProtection.captureAllowed, isFalse);
    expect(store.writes, isEmpty);
  });

  test(
    'saved explicit permission is restored without discarding scopes',
    () async {
      store.allowed = true;
      await ScreenshotProtection.initialize();
      final scope = ScreenshotProtection.protect();
      await Future<void>.delayed(Duration.zero);
      expect(ScreenshotProtection.captureAllowed, isTrue);
      expect(ScreenshotProtection.isProtected, isFalse);

      await ScreenshotProtection.setCaptureAllowed(allowed: false);
      expect(ScreenshotProtection.isProtected, isTrue);
      scope.dispose();
      await ScreenshotProtection.disable();
      expect(ScreenshotProtection.isProtected, isFalse);
    },
  );

  test('unreadable preference retains protection', () async {
    store.failRead = true;
    await ScreenshotProtection.initialize();
    await ScreenshotProtection.enable();
    expect(ScreenshotProtection.captureAllowed, isFalse);
    expect(ScreenshotProtection.isProtected, isTrue);
    await ScreenshotProtection.disable();
  });

  test('protection remains enabled while the saved permission loads', () async {
    store.allowed = true;
    store.readGate = Completer<void>();
    await ScreenshotProtection.enable();
    final initialization = ScreenshotProtection.initialize();
    await Future<void>.delayed(Duration.zero);
    expect(ScreenshotProtection.captureAllowed, isFalse);
    expect(ScreenshotProtection.isProtected, isTrue);
    store.readGate!.complete();
    await initialization;
    expect(ScreenshotProtection.captureAllowed, isTrue);
    expect(ScreenshotProtection.isProtected, isFalse);
    await ScreenshotProtection.disable();
  });

  test('opt-out does not release nested protection scopes', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
    final first = ScreenshotProtection.protect();
    final second = ScreenshotProtection.protect();
    await Future<void>.delayed(Duration.zero);
    await ScreenshotProtection.setCaptureAllowed(allowed: true);
    expect(ScreenshotProtection.isProtected, isFalse);
    first.dispose();
    await ScreenshotProtection.setCaptureAllowed(allowed: false);
    expect(ScreenshotProtection.isProtected, isTrue);
    second.dispose();
    await ScreenshotProtection.disable();
    expect(ScreenshotProtection.isProtected, isFalse);
    expect(store.writes, [true, false]);
    expect(calls, [
      'enableScreenshotProtection',
      'disableScreenshotProtection',
      'enableScreenshotProtection',
      'disableScreenshotProtection',
    ]);
  });

  test(
    'screens opened while capture is allowed are protected when restored',
    () async {
      await ScreenshotProtection.setCaptureAllowed(allowed: true);
      final scope = ScreenshotProtection.protect();
      await Future<void>.delayed(Duration.zero);
      expect(ScreenshotProtection.isProtected, isFalse);
      await ScreenshotProtection.setCaptureAllowed(allowed: false);
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(ScreenshotProtection.isProtected, isTrue);
      scope.dispose();
      await ScreenshotProtection.disable();
    },
  );

  test(
    'permission listeners change only after persistence and native success',
    () async {
      await ScreenshotProtection.enable();
      final changes = <bool>[];
      void listener() => changes.add(ScreenshotProtection.captureAllowed);
      ScreenshotProtection.captureAllowedListenable.addListener(listener);
      addTearDown(
        () => ScreenshotProtection.captureAllowedListenable.removeListener(
          listener,
        ),
      );
      store.writeGate = Completer<void>();
      final change = ScreenshotProtection.setCaptureAllowed(allowed: true);
      await Future<void>.delayed(Duration.zero);
      expect(changes, isEmpty);
      expect(ScreenshotProtection.isProtected, isFalse);
      store.writeGate!.complete();
      await change;
      expect(changes, [true]);
      expect(ScreenshotProtection.isProtected, isFalse);
      await ScreenshotProtection.disable();
    },
  );

  test(
    'storage failure preserves the current permission and protection',
    () async {
      await ScreenshotProtection.enable();
      store.failWrite = true;
      await expectLater(
        ScreenshotProtection.setCaptureAllowed(allowed: true),
        throwsA(isA<StateError>()),
      );
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(ScreenshotProtection.isProtected, isTrue);

      // A failed write does not poison the serialized security queue.
      store.failWrite = false;
      await ScreenshotProtection.setCaptureAllowed(allowed: true);
      expect(ScreenshotProtection.captureAllowed, isTrue);
      await ScreenshotProtection.disable();
    },
  );

  test('native refusal never persists capture permission', () async {
    await ScreenshotProtection.enable();
    // A native refusal must not attempt to save true and rely on a rollback
    // that could also fail when local storage is unavailable.
    store.failWrite = true;
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    await expectLater(
      ScreenshotProtection.setCaptureAllowed(allowed: true),
      throwsA(isA<PlatformException>()),
    );
    expect(ScreenshotProtection.captureAllowed, isFalse);
    expect(ScreenshotProtection.isProtected, isTrue);
    expect(store.allowed, isFalse);
    expect(store.writes, isEmpty);
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await ScreenshotProtection.disable();
  });

  test(
    'native disable failure does not falsely mark a screen unprotected',
    () async {
      await ScreenshotProtection.enable();
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      await ScreenshotProtection.disable();
      expect(ScreenshotProtection.isProtected, isTrue);
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      await ScreenshotProtection.enable();
      await ScreenshotProtection.disable();
      expect(ScreenshotProtection.isProtected, isFalse);
    },
  );

  test('native exception does not save successful opt-out', () async {
    await ScreenshotProtection.enable();
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'native-failure'),
    );
    await expectLater(
      ScreenshotProtection.setCaptureAllowed(allowed: true),
      throwsA(isA<PlatformException>()),
    );
    expect(ScreenshotProtection.captureAllowed, isFalse);
    expect(ScreenshotProtection.isProtected, isTrue);
    expect(store.allowed, isFalse);
    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await ScreenshotProtection.disable();
  });

  test(
    'failed native restoration never revives permission after restart',
    () async {
      await ScreenshotProtection.setCaptureAllowed(allowed: true);
      await ScreenshotProtection.enable();
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      await expectLater(
        ScreenshotProtection.setCaptureAllowed(allowed: false),
        throwsA(isA<PlatformException>()),
      );
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(ScreenshotProtection.isProtected, isFalse);
      expect(store.allowed, isFalse);
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      await ScreenshotProtection.setCaptureAllowed(allowed: false);
      expect(ScreenshotProtection.isProtected, isTrue);
      await ScreenshotProtection.disable();
    },
  );

  test(
    'quick setting changes persist in order and restore protection',
    () async {
      await ScreenshotProtection.enable();
      await Future.wait([
        ScreenshotProtection.setCaptureAllowed(allowed: true),
        ScreenshotProtection.setCaptureAllowed(allowed: false),
      ]);
      expect(store.writes, [true, false]);
      expect(store.allowed, isFalse);
      expect(ScreenshotProtection.captureAllowed, isFalse);
      expect(ScreenshotProtection.isProtected, isTrue);
      await ScreenshotProtection.disable();
    },
  );

  test(
    'late native enable cannot override a subsequent capture opt-out',
    () async {
      final enableStarted = Completer<void>();
      final allowEnable = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'enableScreenshotProtection') {
          enableStarted.complete();
          await allowEnable.future;
        }
        return true;
      });
      final scope = ScreenshotProtection.protect();
      await enableStarted.future;
      final setting = ScreenshotProtection.setCaptureAllowed(allowed: true);
      allowEnable.complete();
      await setting;
      expect(ScreenshotProtection.captureAllowed, isTrue);
      expect(ScreenshotProtection.isProtected, isFalse);
      scope.dispose();
      await ScreenshotProtection.disable();
    },
  );
}

class _MemoryPreferenceStore extends ScreenshotPreferenceStore {
  bool allowed = false;
  bool failRead = false;
  bool failWrite = false;
  int reads = 0;
  final writes = <bool>[];
  Completer<void>? readGate;
  Completer<void>? writeGate;

  @override
  Future<bool> read() async {
    reads++;
    if (readGate != null) await readGate!.future;
    if (failRead) throw StateError('Preference unavailable');
    return allowed;
  }

  @override
  Future<void> write({required bool allowed}) async {
    writes.add(allowed);
    if (writeGate != null) await writeGate!.future;
    if (failWrite) throw StateError('Preference unavailable');
    this.allowed = allowed;
  }
}
