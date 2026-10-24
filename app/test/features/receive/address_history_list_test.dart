import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/features/receive/receive_viewmodel.dart';
import 'package:pirate_wallet/features/receive/widgets/address_history_list.dart';
import 'package:pirate_wallet/ui/molecules/p_card.dart';

AddressInfo _address(int index, {bool archived = false}) {
  return AddressInfo(
    addressId: index,
    address: 'zs1address$index',
    label: 'Address $index',
    createdAt: DateTime.fromMillisecondsSinceEpoch(index * 1000),
    diversifierIndex: index,
    isArchived: archived,
  );
}

Widget _history(
  List<AddressInfo> addresses, {
  bool showArchived = false,
  double textScale = 1,
}) {
  return MaterialApp(
    theme: ThemeData(splashFactory: InkRipple.splashFactory),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: CustomScrollView(
        slivers: [
          AddressHistorySliver(
            addresses: addresses,
            showArchived: showArchived,
            onCopy: (_) {},
            onLabel: (_) {},
            onColorTag: (_) {},
            onTogglePin: (_) {},
            onArchive: (_) {},
            onOpen: (_) {},
          ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets(
    'address history keeps exact balances together at narrow large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final address = AddressInfo(
        addressId: 1,
        address: 'zs1exampleaddressforlayouttestingonlynotforpayments',
        label: 'Savings',
        createdAt: DateTime(2026, 8, 20),
        diversifierIndex: 1,
        balance: BigInt.from(12345678912345678),
        pending: BigInt.one,
      );
      await tester.pumpWidget(_history([address], textScale: 1.6));
      await tester.pumpAndSettle();
      final amount = find.text('Balance 123456789.12345678 ARRR');
      expect(amount, findsOneWidget);
      final text = tester.widget<Text>(amount);
      expect(text.softWrap, isFalse);
      expect(text.maxLines, 1);
      expect(
        tester.getTopLeft(amount).dx,
        lessThan(tester.getTopLeft(find.text('Savings')).dx),
        reason:
            'Amounts must use the card width, not the indented title column',
      );
      expect(find.text('Pending 0.00000001 ARRR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'address history preserves an atomic unit beyond double precision',
    (tester) async {
      final address = _address(1)
          .copyWith(balance: BigInt.parse('9007199254740993'));
      await tester.pumpWidget(_history([address]));
      expect(find.text('Balance 90071992.54740993 ARRR'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('builds a large address history lazily', (tester) async {
    final addresses = List.generate(3001, _address);

    await tester.pumpWidget(_history(addresses));
    await tester.pump();

    expect(find.byKey(const ValueKey('address-history-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('address-history-3000')), findsNothing);
    expect(find.byType(PCard).evaluate().length, lessThan(30));
  });

  testWidgets('exposes pinning as a direct address action', (tester) async {
    AddressInfo? toggled;
    final address = _address(4);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              AddressHistorySliver(
                addresses: [address],
                onCopy: (_) {},
                onLabel: (_) {},
                onColorTag: (_) {},
                onTogglePin: (value) => toggled = value,
                onArchive: (_) {},
                onOpen: (_) {},
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Pin address'));
    expect(toggled, same(address));
  });

  testWidgets('keeps address actions large enough for touch input', (
    tester,
  ) async {
    await tester.pumpWidget(_history([_address(7)]));
    await tester.pump();

    for (final tooltip in ['Pin address', 'Copy address']) {
      final button = find.byTooltip(tooltip);
      final size = tester.getSize(button);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('explains an empty archived view', (tester) async {
    await tester.pumpWidget(_history(const [], showArchived: true));

    expect(find.text('No archived addresses.'), findsOneWidget);
    expect(
      find.text('Addresses you archive will appear here.'),
      findsOneWidget,
    );
  });
}
