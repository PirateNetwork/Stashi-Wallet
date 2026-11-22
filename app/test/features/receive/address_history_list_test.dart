import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart'
    show AddressBookColorTag;
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/themes/theme_registry.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/receive/receive_viewmodel.dart';
import 'package:pirate_wallet/features/receive/widgets/address_history_list.dart';
import 'package:pirate_wallet/ui/atoms/p_icon.dart';
import 'package:pirate_wallet/ui/molecules/p_card.dart';
import 'package:pirate_wallet/ui/organisms/p_app_bar.dart';

import '../../support/test_font_loader.dart';
import '../../support/tooltip_finder.dart';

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
  ThemeData? theme,
  bool previewHeader = false,
}) {
  return MaterialApp(
    theme: theme ?? ThemeData(splashFactory: InkRipple.splashFactory),
    themeAnimationDuration: Duration.zero,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: RepaintBoundary(
        key: const ValueKey('receive-address-capture'),
        child: child,
      ),
    ),
    home: Scaffold(
      appBar: previewHeader ? const PAppBar(title: 'Receive') : null,
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: previewHeader ? const EdgeInsets.all(24) : EdgeInsets.zero,
            sliver: AddressHistorySliver(
              addresses: addresses,
              showArchived: showArchived,
              onCopy: (_) {},
              onLabel: (_) {},
              onColorTag: (_) {},
              onTogglePin: (_) {},
              onArchive: (_) {},
              onOpen: (_) {},
            ),
          ),
        ],
      ),
    ),
  );
}

double _contrast(Color foreground, Color background) {
  final first = foreground.computeLuminance();
  final second = background.computeLuminance();
  return (math.max(first, second) + 0.05) / (math.min(first, second) + 0.05);
}

void _expectAddressIconContrast(WidgetTester tester, AddressInfo address) {
  final card = find.byKey(ValueKey('address-history-${address.addressId}'));
  final leadingIcon = find.descendant(
    of: card,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is PIcon &&
          widget.size == 20 &&
          [
            Icons.check_circle,
            Icons.archive_outlined,
            Icons.shield_outlined,
          ].contains(widget.icon),
    ),
  );
  final background = tester.widget<Container>(
    find.ancestor(
      of: leadingIcon,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.constraints?.maxWidth == 40 &&
            widget.constraints?.maxHeight == 40,
      ),
    ),
  );
  final fill = (background.decoration! as BoxDecoration).color!;
  final foreground = tester.widget<PIcon>(leadingIcon).color!;
  expect(
    _contrast(foreground, fill),
    greaterThanOrEqualTo(4.5),
    reason: 'The address glyph must be readable on its actual fill.',
  );
}

Future<void> _capture(WidgetTester tester, String name) async {
  final directory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
  if (directory == null) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('receive-address-capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await Directory(directory).create(recursive: true);
    await File('$directory/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    await loadTestFont(
      'JetBrainsMono',
      'assets/fonts/JetBrainsMono/JetBrainsMono.ttf',
    );
  });
  for (final definition in WalletThemes.all) {
    for (final brightness in Brightness.values) {
      testWidgets(
        '${definition.id} $brightness address icons contrast with every fill',
        (tester) async {
          final palette = definition.palette(brightness);
          final theme = brightness == Brightness.light
              ? PTheme.light(palette: palette)
              : PTheme.dark(palette: palette);
          // A local theme must win over the compatibility palette used elsewhere.
          AppColors.syncWithTheme(
            brightness == Brightness.light ? Brightness.dark : Brightness.light,
          );
          addTearDown(() => AppColors.syncWithTheme(Brightness.dark));
          final states = [
            _address(1).copyWith(isActive: true),
            _address(2, archived: true),
            for (final tag in AddressBookColorTag.values)
              _address(3).copyWith(colorTag: tag),
          ];
          for (final address in states) {
            await tester.pumpWidget(_history([address], theme: theme));
            await tester.pumpAndSettle();
            _expectAddressIconContrast(tester, address);
            if (address.colorTag != AddressBookColorTag.none) {
              final fill = tester
                  .widgetList<Container>(
                    find.descendant(
                      of: find.byKey(const ValueKey('address-history-3')),
                      matching: find.byType(Container),
                    ),
                  )
                  .where((widget) => widget.constraints?.maxWidth == 40)
                  .single;
              expect(
                (fill.decoration! as BoxDecoration).color,
                Color(address.colorTag.colorValue),
                reason: 'Fixing contrast must preserve the selected color tag.',
              );
            }
            expect(tester.takeException(), isNull);
          }
        },
      );
    }
  }

  for (final (label, size, brightness, scale) in [
    ('desktop-dark', const Size(1200, 1000), Brightness.dark, 1.0),
    ('desktop-light', const Size(1200, 1000), Brightness.light, 1.0),
    ('phone-dark', const Size(390, 844), Brightness.dark, 1.0),
    ('phone-large-text', const Size(320, 900), Brightness.dark, 2.0),
  ]) {
    testWidgets('address history preview at $label', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final addresses = [
        _address(1).copyWith(
          label: 'Current address',
          isActive: true,
          createdAt: DateTime.now().subtract(const Duration(days: 2)),
        ),
        _address(2).copyWith(
          label: 'Savings',
          isPinned: true,
          colorTag: AddressBookColorTag.yellow,
          balance: BigInt.from(34100000000),
          createdAt: DateTime.now().subtract(const Duration(days: 10)),
        ),
        _address(3).copyWith(
          label: 'Previously shared address',
          wasShared: true,
          createdAt: DateTime.now().subtract(const Duration(days: 25)),
        ),
      ];
      await tester.pumpWidget(
        _history(
          addresses,
          theme: brightness == Brightness.dark ? PTheme.dark() : PTheme.light(),
          textScale: scale,
          previewHeader: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, 'receive-addresses-$label');
    });
  }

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

    await tester.tap(findMaterialTooltip('Pin address'));
    expect(toggled, same(address));
  });

  testWidgets('keeps address actions large enough for touch input', (
    tester,
  ) async {
    await tester.pumpWidget(_history([_address(7)]));
    await tester.pump();

    for (final tooltip in ['Pin address', 'Copy address']) {
      final button = findMaterialTooltip(tooltip);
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
