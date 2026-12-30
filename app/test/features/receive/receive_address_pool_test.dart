import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart'
    show KeyGroupInfo, KeyTypeInfo;
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/receive/receive_viewmodel.dart';
import 'package:pirate_wallet/features/receive/widgets/address_qr_widget.dart';
import 'package:pirate_wallet/ui/molecules/p_help.dart';

const _ironwoodOnlyGroup = KeyGroupInfo(
  id: 1,
  label: 'Ironwood only',
  keyType: KeyTypeInfo.importedViewing,
  spendable: false,
  hasSapling: false,
  hasIronwood: true,
  birthdayHeight: 100,
  createdAt: 1700000000,
);

const _saplingOnlyGroup = KeyGroupInfo(
  id: 2,
  label: 'Sapling only',
  keyType: KeyTypeInfo.importedViewing,
  spendable: false,
  hasSapling: true,
  hasIronwood: false,
  birthdayHeight: 100,
  createdAt: 1700000000,
);

const _mixedSeedGroup = KeyGroupInfo(
  id: 3,
  label: 'Seed',
  keyType: KeyTypeInfo.seed,
  seedAccountIndex: 0,
  spendable: true,
  hasSapling: true,
  hasIronwood: true,
  birthdayHeight: 100,
  createdAt: 1700000000,
);

void main() {
  group('resolveReceiveAddressPool', () {
    test(
      'uses wallet key-group metadata and exact HRPs without falling back blindly to Sapling',
      () {
        expect(
          resolveReceiveAddressPool(
            'pirate1exampleironwoodaddress',
            keyGroups: const [_mixedSeedGroup],
          ),
          ReceiveAddressPool.ironwood,
        );
        expect(
          resolveReceiveAddressPool(
            'pirate-test1exampleironwoodaddress',
            keyGroups: const [_mixedSeedGroup],
          ),
          ReceiveAddressPool.ironwood,
        );
        expect(
          resolveReceiveAddressPool(
            'zs1examplesaplingaddress',
            keyGroups: const [_mixedSeedGroup],
          ),
          ReceiveAddressPool.sapling,
        );
        expect(
          resolveReceiveAddressPool(
            'zregtestsapling1examplesaplingaddress',
            keyGroups: const [_mixedSeedGroup],
          ),
          ReceiveAddressPool.sapling,
        );

        // Unrecognized address in a mixed wallet must return null, never Sapling.
        expect(
          resolveReceiveAddressPool(
            'pirate-unknown-format',
            keyGroups: const [_mixedSeedGroup],
          ),
          isNull,
        );
        expect(resolveReceiveAddressPool('not-a-valid-address'), isNull);

        // Single-pool wallet metadata establishes pool when matched via history.
        final history = [
          AddressInfo(
            address: 'pirate1watched',
            keyId: 1,
            createdAt: DateTime.utc(2026),
          ),
          AddressInfo(
            address: 'zs1watched',
            keyId: 2,
            createdAt: DateTime.utc(2026),
          ),
        ];
        expect(
          resolveReceiveAddressPool(
            'pirate1watched',
            keyGroups: const [_ironwoodOnlyGroup, _saplingOnlyGroup],
            addressHistory: history,
          ),
          ReceiveAddressPool.ironwood,
        );
        expect(
          resolveReceiveAddressPool(
            'zs1watched',
            keyGroups: const [_ironwoodOnlyGroup, _saplingOnlyGroup],
            addressHistory: history,
          ),
          ReceiveAddressPool.sapling,
        );
      },
    );
  });

  testWidgets(
    'AddressQRWidget integrates compact pool label and helper in the header',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: AddressQRWidget(
                address: 'pirate1exampleironwoodaddress',
                addressPool: ReceiveAddressPool.ironwood,
                onCopy: () {},
                onShare: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Shielded Ironwood address'), findsOneWidget);
      expect(find.byType(PHelpButton), findsOneWidget);
      expect(find.textContaining('Manage keys & addresses'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: AddressQRWidget(
                address: 'zs1examplesaplingaddress',
                addressPool: ReceiveAddressPool.sapling,
                onCopy: () {},
                onShare: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Shielded Sapling address'), findsOneWidget);
      expect(find.byType(PHelpButton), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: PTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: AddressQRWidget(
                address: 'unrecognized-address',
                addressPool: null,
                onCopy: () {},
                onShare: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Shielded address'), findsOneWidget);
      expect(find.byType(PHelpButton), findsNothing);
    },
  );
}
