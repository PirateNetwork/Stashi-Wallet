import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/desktop/desktop_menu_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.pirate.wallet/menu');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> nativeCommand(String method) => messenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(MethodCall(method)),
    null,
  );

  test('only the Settings action invokes the navigation callback', () async {
    var calls = 0;
    final bridge = DesktopMenuBridge(openSettings: () => calls++);
    bridge.initialize();
    addTearDown(bridge.dispose);

    await nativeCommand('openSettings');
    expect(calls, 1);
    await nativeCommand('unsupportedAction');
    expect(calls, 1);
  });

  test('disposing removes the native event handler', () async {
    var calls = 0;
    final bridge = DesktopMenuBridge(openSettings: () => calls++);
    bridge.initialize();
    bridge.dispose();
    await nativeCommand('openSettings');
    expect(calls, 0);
  });

  test('macOS Command-comma is wired to the matching native action', () {
    final menu = File('macos/Runner/Base.lproj/MainMenu.xib')
        .readAsStringSync();
    final delegate = File('macos/Runner/AppDelegate.swift').readAsStringSync();
    expect(menu, contains('title="Settings…" keyEquivalent=","'));
    expect(menu, contains('selector="showSettings:" target="Voe-Tx-rLC"'));
    expect(delegate, contains('@IBAction func showSettings('));
    expect(delegate, contains('name: "com.pirate.wallet/menu"'));
    expect(delegate, contains('invokeMethod("openSettings", arguments: nil)'));
  });
}
