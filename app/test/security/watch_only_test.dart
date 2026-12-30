import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/features/settings/watch_only_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

const _walletId = 'fixture-wallet';
const _accountId = 7;
const _receiveAddress = 'pirate1fixture-address';
const _viewingKey = 'fixture-ironwood-viewing-key';

class _ViewingKeyApi extends Fake implements RustLibApi {
  final exports = <int>[];

  @override
  Future<bool> crateApiVerifyAppPassphrase({
    required String passphrase,
  }) async => passphrase == 'disposable fixture passphrase';

  @override
  Future<String?> crateApiGetActiveWallet() async => _walletId;

  @override
  Future<String> crateApiCurrentReceiveAddress({
    required String walletId,
  }) async => _receiveAddress;

  @override
  Future<List<AddressBalanceInfo>> crateApiListAddressBalances({
    required String walletId,
    int? keyId,
  }) async => [
    AddressBalanceInfo(
      address: _receiveAddress,
      keyId: _accountId,
      addressId: 1,
      diversifierIndex: 0,
      createdAt: 0,
      balance: BigInt.zero,
      spendable: BigInt.zero,
      pending: BigInt.zero,
      colorTag: AddressBookColorTag.none,
    ),
  ];

  @override
  Future<KeyViewingExportInfo> crateApiExportKeyGroupViewingKeys({
    required String walletId,
    required int keyId,
  }) async {
    expect(walletId, _walletId);
    exports.add(keyId);
    return const KeyViewingExportInfo(
      keyId: _accountId,
      saplingViewingKey: 'fixture-sapling-viewing-key',
      ironwoodViewingKey: _viewingKey,
    );
  }

  @override
  Future<KeyExportInfo> crateApiExportKeyGroupKeys({
    required String walletId,
    required int keyId,
  }) async {
    fail('Viewing-key export must not call exportKeyGroupKeys');
  }
}

void main() {
  testWidgets(
    'viewing-key export requires verification and uses the active pool',
    (tester) async {
      final api = _ViewingKeyApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: WatchOnlyScreen())),
      );

      final export = find.widgetWithText(PButton, 'Export');
      await tester.ensureVisible(export);
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(find.text('Verify passphrase'), findsOneWidget);
      expect(api.exports, isEmpty);

      await tester.enterText(find.byType(TextField), 'incorrect');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.text('Passphrase is incorrect'), findsOneWidget);
      expect(api.exports, isEmpty);
      expect(find.text(_viewingKey), findsNothing);

      await tester.enterText(
        find.byType(TextField),
        'disposable fixture passphrase',
      );
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(api.exports, [_accountId]);
      expect(find.text(_viewingKey), findsOneWidget);
      expect(find.text('fixture-sapling-viewing-key'), findsNothing);
      expect(find.text('fixture-spending-key'), findsNothing);
    },
  );
}
