import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/settings/widgets/wallet_rescan_dialog.dart';

const _vaultWallet = WalletMeta(
  id: 'vault',
  name: 'Cold Vault',
  createdAt: 0,
  watchOnly: false,
  birthdayHeight: 2400000,
  networkType: 'mainnet',
);

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  String? build() => 'daily';
}

void main() {
  Future<void> pumpHost(
    WidgetTester tester, {
    required Future<int?> Function(String walletId) checkpointLookup,
    required Future<void> Function(String walletId, int fromHeight) rescanHandler,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeWalletProvider.overrideWith(_ActiveWallet.new),
          walletsProvider.overrideWith((ref) async => const [_vaultWallet]),
          walletRescanCheckpointLookupProvider.overrideWithValue(
            checkpointLookup,
          ),
          rescanWalletProvider.overrideWithValue(rescanHandler),
        ],
        child: MaterialApp(
          theme: PTheme.dark(),
          builder: (context, child) {
            AppColors.syncWithTheme(Theme.of(context).brightness);
            return child ?? const SizedBox.shrink();
          },
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () =>
                    showWalletRescanDialog(context, wallet: _vaultWallet),
                child: const Text('Open rescan'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'delayed checkpoint lookup does not overwrite a height the user has already edited',
    (tester) async {
      final checkpointCompleter = Completer<int?>();
      final rescans = <(String, int)>[];

      await pumpHost(
        tester,
        checkpointLookup: (_) => checkpointCompleter.future,
        rescanHandler: (walletId, height) async => rescans.add((walletId, height)),
      );

      await tester.tap(find.text('Open rescan'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '2400000'), findsOneWidget);

      // User types a custom height before the checkpoint lookup resolves.
      await tester.enterText(find.byType(TextField), '1234567');
      await tester.pump();
      expect(find.widgetWithText(TextField, '1234567'), findsOneWidget);

      // Delayed checkpoint lookup now resolves with a different height.
      checkpointCompleter.complete(2999000);
      await tester.pumpAndSettle();

      // The user's typed height must be preserved untouched.
      expect(find.widgetWithText(TextField, '1234567'), findsOneWidget);
      expect(find.text('Use suggested height (2999000)'), findsOneWidget);

      // Confirm submits the user's edited height, not the late suggestion.
      await tester.tap(find.text('Rescan'));
      await tester.pumpAndSettle();
      expect(rescans, [('vault', 1234567)]);
      expect(
        find.text('Rescan started from block 1234567'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'awaits backend acceptance before showing Rescan started and shows single sanitized error on rejection',
    (tester) async {
      final backendGate = Completer<void>();

      await pumpHost(
        tester,
        checkpointLookup: (_) async => null,
        rescanHandler: (walletId, height) => backendGate.future,
      );

      await tester.tap(find.text('Open rescan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rescan'));
      await tester.pump();

      // Must NOT show success notification before backend accepts.
      expect(find.textContaining('Rescan started'), findsNothing);

      // Reject with a raw backend exception containing a private path.
      backendGate.completeError(
        StateError('sqlite /Users/private/wallet.db: database is locked'),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Rescan started'), findsNothing);
      expect(find.textContaining('/Users/private/wallet.db'), findsNothing);
      expect(
        find.text('Your wallet is busy. Wait a moment, then try again.'),
        findsOneWidget,
      );
    },
  );
}
