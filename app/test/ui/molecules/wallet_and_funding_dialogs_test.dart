import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:decimal/decimal.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_funding_balance_card.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';
import 'package:pirate_wallet/ui/molecules/p_dialog.dart';
import 'package:pirate_wallet/ui/molecules/wallet_switcher.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../support/test_font_loader.dart';

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  String? build() => 'active-wallet';
}

const _captureKey = ValueKey('dialog-capture');

Future<void> _capture(WidgetTester tester, String name) async {
  final output = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
  if (output == null) return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_captureKey),
    );
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Widget _app(Widget child, {required bool dark, double textScale = 1}) =>
    MaterialApp(
      theme: dark ? PTheme.dark() : PTheme.light(),
      builder: (context, child) => RepaintBoundary(
        key: _captureKey,
        child: MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    );

void main() {
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    await loadTestFont(
      'JetBrainsMono',
      'assets/fonts/JetBrainsMono/JetBrainsMono.ttf',
    );
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  testWidgets('deposit load failures can retry without copying stale data', (
    tester,
  ) async {
    var request = Completer<String>();
    var calls = 0;
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => PButton(
            text: 'Deposit LTC',
            onPressed: () => showSwapDepositAddressDialog(
              context,
              asset: SwapAsset.ltc,
              getAddress: () {
                calls++;
                return request.future;
              },
            ),
          ),
        ),
        dark: true,
      ),
    );
    await tester.tap(find.text('Deposit LTC'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final copy = find.ancestor(
      of: find.text('Copy address'),
      matching: find.byType(PButton),
    );
    expect(tester.widget<PButton>(copy).onPressed, isNull);
    request.completeError(StateError('must not display transport details'));
    await tester.pumpAndSettle();
    expect(find.text('Error loading address'), findsOneWidget);
    expect(find.textContaining('transport details'), findsNothing);
    request = Completer<String>();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(calls, 2);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    request.complete('fixture-restored-deposit-address');
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(tester.widget<PButton>(copy).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a synchronous address failure is contained by the deposit dialog',
    (tester) async {
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => PButton(
              text: 'Deposit LTC',
              onPressed: () => showSwapDepositAddressDialog(
                context,
                asset: SwapAsset.ltc,
                getAddress: () => throw StateError('private transport failure'),
              ),
            ),
          ),
          dark: true,
        ),
      );
      await tester.tap(find.text('Deposit LTC'));
      await tester.pumpAndSettle();
      expect(find.text('Error loading address'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('private transport'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dark in [true, false]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets(
      'wallet dialog keeps Add wallet outlined before hover ($mode)',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activeWalletProvider.overrideWith(_ActiveWallet.new),
              walletsProvider.overrideWith(
                (ref) async => const [
                  WalletMeta(
                    id: 'daily-wallet',
                    name: 'Daily wallet',
                    createdAt: 0,
                    watchOnly: false,
                    birthdayHeight: 3500000,
                  ),
                  WalletMeta(
                    id: 'active-wallet',
                    name: 'My Pirate Wallet',
                    createdAt: 0,
                    watchOnly: false,
                    birthdayHeight: 3500000,
                  ),
                  WalletMeta(
                    id: 'view-wallet',
                    name: 'View-only wallet',
                    createdAt: 0,
                    watchOnly: true,
                    birthdayHeight: 3500000,
                  ),
                ],
              ),
              walletKeyGroupsProvider.overrideWith(
                (ref, walletId) async => const [
                  KeyGroupInfo(
                    id: 1,
                    label: 'Primary account',
                    keyType: KeyTypeInfo.seed,
                    spendable: true,
                    hasSapling: true,
                    hasIronwood: true,
                    seedAccountIndex: 0,
                    birthdayHeight: 3500000,
                    createdAt: 0,
                  ),
                ],
              ),
            ],
            child: _app(
              Builder(
                builder: (context) => PButton(
                  text: 'Open wallets',
                  onPressed: () => PDialog.show<void>(
                    context: context,
                    title: 'Wallets',
                    content: const WalletManagementList(),
                    actions: const [
                      PDialogAction(
                        label: 'Close',
                        variant: PButtonVariant.outline,
                      ),
                    ],
                  ),
                ),
              ),
              dark: dark,
            ),
          ),
        );
        await tester.tap(find.text('Open wallets'));
        await tester.pumpAndSettle();
        final add = find.ancestor(
          of: find.text('Add wallet'),
          matching: find.byType(PButton),
        );
        expect(tester.widget<PButton>(add).variant, PButtonVariant.outline);
        expect(find.text('Active'), findsOneWidget);
        expect(find.text('View only'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _capture(tester, 'wallets-dialog-$mode');
      },
    );

    for (final size in [const Size(1000, 900), const Size(320, 844)]) {
      final handset = size.width < 600;
      final layout = handset ? 'phone-large-text' : 'desktop';
      testWidgets('withdrawal Max includes fees ($mode $layout)', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        const address =
            'pirate1abcdefghijklmnoprstuvwxyz23456789abcdefghijklmnoprstuvwxyz23456789abcdefg';
        final sent = <({SwapAsset asset, String address, Decimal? amount})>[];
        await tester.pumpWidget(
          _app(
            SwapFundingBalanceCard(
              ltcBalance: Decimal.parse('1.5'),
              arrrBalance: Decimal.one,
              varrrBalance: Decimal.zero,
              isLoading: false,
              isActionPending: false,
              onRefresh: () {},
              onGetDepositAddress: (_) async => address,
              onWithdrawAsset:
                  ({required asset, required address, required amount}) async =>
                      sent.add((
                        asset: asset,
                        address: address,
                        amount: amount,
                      )),
            ),
            dark: dark,
            textScale: handset ? 1.6 : 1,
          ),
        );
        await tester.tap(find.text('Manage swap funds'));
        await tester.pumpAndSettle();
        final dialog = find.byKey(const ValueKey('swap-withdrawal-dialog'));
        final withdraw = find.text('Withdraw');
        final arrr = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('ARRR'),
        );
        const notice =
            'The network fee is deducted from the available balance.';
        final send = find.descendant(
          of: dialog,
          matching: find.widgetWithText(PButton, 'Withdraw'),
        );

        Future<void> openWithdrawal() async {
          await tester.ensureVisible(withdraw);
          await tester.tap(withdraw);
          await tester.pumpAndSettle();
          await tester.tap(arrr);
          await tester.pumpAndSettle();
        }

        await openWithdrawal();
        final fields = find.descendant(
          of: dialog,
          matching: find.byType(TextField),
        );
        final emptyAddressHeight = tester.getSize(fields.first).height;
        await tester.enterText(fields.first, address);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(fields.first).height,
          greaterThan(emptyAddressHeight),
        );
        await tester.tap(find.text('Max'));
        await tester.pumpAndSettle();
        expect(find.text(notice), findsOneWidget);
        expect(tester.widget<TextField>(fields.last).controller!.text, '1');
        if (handset) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 310);
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(send);
        expect(send.hitTestable(), findsOneWidget);
        await tester.tap(send);
        await tester.pumpAndSettle();
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(sent.single, (
          asset: SwapAsset.arrr,
          address: address,
          amount: null,
        ));
        expect(tester.takeException(), isNull);

        await openWithdrawal();
        await tester.enterText(fields.first, address);
        await tester.tap(find.text('Max'));
        await tester.pumpAndSettle();
        await tester.enterText(fields.last, '0.5');
        await tester.pumpAndSettle();
        expect(find.text(notice), findsNothing);
        await tester.ensureVisible(send);
        await tester.tap(send);
        await tester.pumpAndSettle();
        expect(sent.last, (
          asset: SwapAsset.arrr,
          address: address,
          amount: Decimal.parse('0.5'),
        ));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'funding and deposit remain readable with exact copy ($mode $layout)',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          const address = 'fixture-ltc-deposit-address-not-for-payments';
          String? copied;
          final requested = <SwapAsset>[];
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          await tester.pumpWidget(
            _app(
              SwapFundingBalanceCard(
                ltcBalance: Decimal.parse('1.5'),
                arrrBalance: Decimal.fromInt(341),
                varrrBalance: Decimal.zero,
                isLoading: false,
                isActionPending: false,
                onRefresh: () {},
                onGetDepositAddress: (asset) async {
                  requested.add(asset);
                  return address;
                },
                onWithdrawAsset: ({
                  required asset,
                  required address,
                  required amount,
                }) async {},
              ),
              dark: dark,
              textScale: handset ? 1.6 : 1,
            ),
          );
          await tester.tap(find.text('Manage swap funds'));
          await tester.pumpAndSettle();
          await _capture(tester, 'swap-balances-$mode-$layout');
          await tester.ensureVisible(find.text('Deposit'));
          await tester.tap(find.text('Deposit'));
          await tester.pumpAndSettle();
          final ltc = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('LTC'),
          );
          await tester.ensureVisible(ltc);
          await tester.tap(ltc);
          await tester.pumpAndSettle();
          expect(requested, [SwapAsset.ltc]);
          expect(find.byType(QrImageView), findsOneWidget);
          expect(
            tester.widget<SelectableText>(find.byType(SelectableText)).data,
            address,
          );
          final panel = tester.widget<DecoratedBox>(
            find.byKey(const ValueKey('swap-deposit-address-panel')),
          );
          final colors = AppColors.of(
            tester.element(find.byKey(const ValueKey('swap-deposit-dialog'))),
          );
          expect(
            (panel.decoration as BoxDecoration).color,
            colors.backgroundPanel,
          );
          expect(find.textContaining('Komodo Wallet'), findsNothing);
          await tester.ensureVisible(find.text('Copy address'));
          await tester.tap(find.text('Copy address'));
          await tester.pumpAndSettle();
          expect(copied, address);
          expect(
            find.byKey(const ValueKey('swap-deposit-dialog')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await _capture(tester, 'swap-deposit-ltc-$mode-$layout');
          await tester.tap(find.text('Close'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('swap-deposit-dialog')),
            findsNothing,
          );
        },
      );
    }
  }
}
