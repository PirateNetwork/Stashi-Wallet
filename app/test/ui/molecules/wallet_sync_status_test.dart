import 'package:flutter/gestures.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_sync_presentation_provider.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/ui/molecules/p_dialog.dart';
import 'package:pirate_wallet/ui/molecules/wallet_sync_status.dart';

import '../../support/test_font_loader.dart';

WalletSyncPresentation _caughtUp(int height) => WalletSyncPresentation(
  status: SyncStatus(
    localHeight: BigInt.from(height),
    targetHeight: BigInt.from(height),
    percent: 100,
    stage: SyncStage.complete,
    blocksPerSecond: 0,
    notesDecrypted: BigInt.zero,
    lastBatchMs: BigInt.zero,
  ),
);

const _summary =
    'Synced\nCurrent wallet block height: 4,200,123\nLast known chain height: 4,200,123';

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(1000, 700),
  double textScale = 1,
  TargetPlatform platform = TargetPlatform.windows,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        walletSyncPresentationProvider.overrideWithValue(_caughtUp(4200123)),
      ],
      child: MaterialApp(
        theme: PTheme.dark().copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: WalletSyncStatusAction(),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _update(WidgetTester tester, WalletSyncPresentation presentation) {
  ProviderScope.containerOf(
    tester.element(find.byKey(WalletSyncStatusAction.actionKey)),
  ).updateOverrides([
    walletSyncPresentationProvider.overrideWithValue(presentation),
  ]);
}

void main() {
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
  });

  testWidgets('desktop hover exposes both observed heights', (tester) async {
    await _pump(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.byKey(WalletSyncStatusAction.actionKey)),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text(_summary), findsOneWidget);
    expect(find.byType(PDialog), findsNothing);
    await mouse.removePointer();
    await tester.pumpAndSettle();
  });

  testWidgets('desktop sync details open from click and keyboard', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();
    expect(find.byType(PDialog), findsOneWidget);
    expect(find.text('Wallet sync status'), findsOneWidget);
    expect(find.text('4,200,123'), findsNWidgets(2));
    expect(
      tester.getCenter(find.text('Close')).dx,
      greaterThan(tester.getCenter(find.byType(PDialog)).dx),
    );

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(PDialog), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(PDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile long press shows height and tap opens a sheet', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    await tester.longPress(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();
    expect(find.text(_summary), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    Tooltip.dismissAllToolTips();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byType(PDialog), findsNothing);
    expect(find.text('4,200,123'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS details use a Cupertino sheet with reachable dismissal', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
    );
    await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();

    expect(
      ModalRoute.of(tester.element(find.text('Wallet sync status'))),
      isA<CupertinoSheetRoute<void>>(),
    );
    expect(find.byType(PDialog), findsNothing);
    expect(find.text('4,200,123'), findsNWidgets(2));
    expect(find.text('Close').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Wallet sync status'), findsNothing);
  });

  testWidgets('tablet details use a dialog with reachable dismissal', (
    tester,
  ) async {
    await _pump(
      tester,
      size: const Size(834, 1194),
      platform: TargetPlatform.android,
    );
    await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();

    expect(find.byType(PDialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Close').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(PDialog), findsNothing);
  });

  testWidgets('open details follow new blocks without reopening', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();
    _update(tester, _caughtUp(4200124));
    await tester.pumpAndSettle();

    expect(find.text('4,200,123'), findsNothing);
    expect(find.text('4,200,124'), findsNWidgets(2));
    expect(find.byType(PDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown heights are unavailable rather than invented blocks', (
    tester,
  ) async {
    await _pump(tester);
    _update(tester, const WalletSyncPresentation());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<Text>(find.byKey(WalletSyncStatusAction.walletHeightKey))
          .data,
      'Unavailable',
    );
    expect(
      tester
          .widget<Text>(find.byKey(WalletSyncStatusAction.chainHeightKey))
          .data,
      'Unavailable',
    );
    expect(find.text('0'), findsNothing);
    expect(find.text('1'), findsNothing);
    expect(find.text('Synced'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow mobile details keep enlarged labels and close reachable',
    (tester) async {
      await _pump(
        tester,
        size: const Size(320, 780),
        textScale: 2,
        platform: TargetPlatform.android,
      );
      await tester.tap(find.byKey(WalletSyncStatusAction.actionKey));
      await tester.pumpAndSettle();

      expect(find.text('Wallet sync status'), findsOneWidget);
      expect(find.text('4,200,123'), findsNWidgets(2));
      expect(find.text('Close').hitTestable(), findsOneWidget);
      final height = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(WalletSyncStatusAction.walletHeightKey),
          matching: find.byType(RichText),
        ),
      );
      final lines = height.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 9),
      );
      expect(lines.map((box) => box.top).toSet(), hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    },
  );
}
