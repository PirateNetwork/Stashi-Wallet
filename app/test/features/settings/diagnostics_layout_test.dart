import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/api/diagnostics.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/settings/screens/diagnostics_screen.dart';

void main() {
  testWidgets('diagnostics reads the checkpoint block time in Unix seconds', (
    tester,
  ) async {
    final blockTime = DateTime.now().subtract(
      const Duration(minutes: 5, seconds: 15),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syncLogsProvider.overrideWith((ref) async => []),
          lastCheckpointProvider.overrideWith(
            (ref) async => CheckpointInfo(
              height: 123456,
              timestamp: blockTime.millisecondsSinceEpoch ~/ 1000,
            ),
          ),
        ],
        child: MaterialApp(
          theme: PTheme.dark(),
          home: const DiagnosticsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('5m ago'), findsOneWidget);
  });

  for (final width in [320.0, 768.0, 1280.0]) {
    testWidgets('diagnostic actions remain readable at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syncLogsProvider.overrideWith((ref) async => []),
            lastCheckpointProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            theme: PTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: const DiagnosticsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final copy = find.widgetWithText(OutlinedButton, 'Copy Redacted Logs');
      final rescan = find.widgetWithText(OutlinedButton, 'Rescan');
      final copyRect = tester.getRect(copy);
      final rescanRect = tester.getRect(rescan);
      if (width < 1000) {
        expect(rescanRect.top, greaterThan(copyRect.bottom));
        expect(copyRect.width, greaterThan(width - 40));
      } else {
        expect(rescanRect.top, copyRect.top);
        expect(rescanRect.left, greaterThan(copyRect.right));
      }
      expect(tester.takeException(), isNull);
    });
  }
}
