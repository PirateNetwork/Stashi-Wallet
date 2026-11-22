import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/payment_disclosure/payment_disclosure_verifier_screen.dart';
import 'package:pirate_wallet/ui/atoms/p_button.dart';

import '../../support/test_font_loader.dart';

const _proof = 'pirate-sapling-payment-disclosure1qpzry9x8gf2tvdw0';
const _address = 'zs1fixture-recipient-address';
const _txid = 'fixture-transaction-id';
const _scope =
    "Only this payment is verified. This does not confirm settlement, verify the whole transaction or reveal the sender's balance.";

class _Wallet extends ActiveWalletNotifier {
  _Wallet(this.walletId);
  final String? walletId;

  @override
  String? build() => walletId;
}

class _Api extends Fake implements RustLibApi {
  String? receivedWallet;
  String? receivedProof;
  int calls = 0;
  String type = 'sapling';
  Error? failure;

  @override
  Future<PaymentDisclosureVerification> crateApiVerifyPaymentDisclosure({
    required String walletId,
    required String disclosure,
  }) async {
    receivedWallet = walletId;
    receivedProof = disclosure;
    calls++;
    if (failure case final error?) throw error;
    return PaymentDisclosureVerification(
      disclosureType: type,
      txid: _txid,
      outputIndex: 2,
      address: _address,
      amount: BigInt.from(123456789),
      memo: 'Complete payment memo, including its final sentence.',
      memoHex: '',
    );
  }
}

Future<void> _pumpVerifier(
  WidgetTester tester, {
  String? walletId = 'wallet-a',
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [activeWalletProvider.overrideWith(() => _Wallet(walletId))],
      child: MaterialApp(
        theme: PTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: RepaintBoundary(
            key: const ValueKey('proof-capture'),
            child: child,
          ),
        ),
        home: const Scaffold(
          body: PaymentDisclosureVerifierScreen(useScaffold: false),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  if (find.text(label).evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      find.text(label),
      220,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  expect(find.text(label).hitTestable(), findsOneWidget);
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _enterProof(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField), _proof);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadTestFont('Inter', 'assets/fonts/Inter/Inter.ttf');
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  late _Api api;
  var clipboard = '';
  setUp(() {
    api = _Api();
    RustLib.initMock(api: api);
    clipboard = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') return {'text': clipboard};
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });
  });
  tearDown(() {
    RustLib.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('one Paste action extracts a supported proof from shared text', (
    tester,
  ) async {
    await _pumpVerifier(tester);
    expect(find.text('Verify a payment proof'), findsOneWidget);
    expect(find.text('Paste'), findsOneWidget);
    clipboard = 'Payment details\n$_proof\nThank you';
    await _tap(tester, 'Paste');
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      _proof,
    );
    await _tap(tester, 'Verify proof');
    expect(api.receivedWallet, 'wallet-a');
    expect(api.receivedProof, _proof);
    expect(api.calls, 1);
    expect(find.text('Payment proof verified'), findsOneWidget);
  });

  testWidgets('protocol detail is optional and states proof limitations', (
    tester,
  ) async {
    await _pumpVerifier(tester, size: const Size(900, 1400));
    expect(find.textContaining('one Sapling output'), findsNothing);
    await _tap(tester, 'How this works');
    expect(find.textContaining('one Sapling output'), findsOneWidget);
    expect(find.textContaining('one Ironwood action'), findsOneWidget);
    expect(find.textContaining('confirm its settlement'), findsOneWidget);
    expect(find.textContaining('same network as the payment'), findsNothing);
    final captureDirectory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
    if (captureDirectory != null) {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('proof-capture')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$captureDirectory/verify-payment-help.png')
            .writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }
    expect(
      find.text(
        'Supported mainnet proofs begin with pirate-sapling-payment-disclosure1 or pirate-ironwood-payment-disclosure1.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<AnimatedRotation>(
            find.byKey(const Key('proof-explanation-chevron')),
          )
          .turns,
      0.5,
    );
    await _tap(tester, 'How this works');
    expect(
      tester
          .widget<AnimatedRotation>(
            find.byKey(const Key('proof-explanation-chevron')),
          )
          .turns,
      0,
    );
  });

  testWidgets('verified result and copied summary retain payment and scope', (
    tester,
  ) async {
    api.type = 'ironwood';
    await _pumpVerifier(tester);
    await _enterProof(tester);
    await _tap(tester, 'Verify proof');
    expect(find.text(_scope), findsOneWidget);
    expect(find.text('1.23456789 ARRR'), findsOneWidget);
    expect(find.text(_address), findsOneWidget);
    expect(find.text(_txid), findsOneWidget);
    expect(find.text('Ironwood action'), findsOneWidget);
    expect(find.text('#2'), findsOneWidget);
    expect(
      find.text('Complete payment memo, including its final sentence.'),
      findsOneWidget,
    );
    await _tap(tester, 'Copy verification summary');
    for (final expected in [
      _scope,
      'ironwood',
      '1.23456789 ARRR',
      _address,
      _txid,
      'Output/action index: 2',
      'Complete payment memo, including its final sentence.',
    ]) {
      expect(clipboard, contains(expected));
    }
  });

  testWidgets('changing a proof removes the previous verification result', (
    tester,
  ) async {
    await _pumpVerifier(tester);
    await _enterProof(tester);
    await _tap(tester, 'Verify proof');
    expect(find.text('Payment proof verified'), findsOneWidget);
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'different proof');
    await tester.pumpAndSettle();
    expect(find.text('Payment proof verified'), findsNothing);
    expect(find.text('Verification result'), findsOneWidget);
  });

  testWidgets('empty proof cannot trigger native verification', (tester) async {
    await _pumpVerifier(tester);
    await _tap(tester, 'Verify proof');
    expect(api.calls, 0);
    expect(find.text('Paste a payment proof first.'), findsOneWidget);
  });

  testWidgets('verification failures remain visible and can be cleared', (
    tester,
  ) async {
    api.failure = StateError('Invalid payment disclosure');
    await _pumpVerifier(tester);
    await _enterProof(tester);
    await _tap(tester, 'Verify proof');
    expect(find.text('Verification failed'), findsOneWidget);
    expect(
      find.text('This does not look like a supported Pirate payment proof.'),
      findsOneWidget,
    );
    await _tap(tester, 'Clear');
    expect(find.text('Verification failed'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('no active wallet explains why verification is unavailable', (
    tester,
  ) async {
    await _pumpVerifier(tester, walletId: null);
    final verify = tester.widget<PButton>(
      find.byWidgetPredicate(
        (widget) => widget is PButton && widget.text == 'Verify proof',
      ),
    );
    expect(verify.onPressed, isNull);
    expect(find.text('No active wallet'), findsOneWidget);
    expect(api.calls, 0);
  });

  testWidgets('proof input and result fit narrow enlarged text', (
    tester,
  ) async {
    await _pumpVerifier(tester, size: const Size(320, 844), textScale: 1.6);
    expect(
      tester.getTopLeft(find.text('Paste')).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(find.text('Payment proof')).dy),
      reason: 'The action must not squeeze the heading into broken words',
    );
    await _enterProof(tester);
    await _tap(tester, 'Verify proof');
    await tester.ensureVisible(find.text('Payment proof verified'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // A success message may briefly cover the bottom of a small viewport.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, 'How this works');
    expect(find.textContaining('one Sapling output'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
