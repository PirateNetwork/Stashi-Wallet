import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/i18n/arb_text_localizer.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/activity/transaction_detail_screen.dart';

import '../../support/test_font_loader.dart';

class _NoActiveWallet extends ActiveWalletNotifier {
  @override
  String? build() => null;
}

const _captureKey = ValueKey('transaction-expiry-capture');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final captureFont = Platform.environment['PIRATE_EXPIRY_CAPTURE_UI_FONT'];
    await loadTestFont('Inter', captureFont ?? 'assets/fonts/Inter/Inter.ttf');
    await loadTestFont('NotoSansSC', 'assets/fonts/NotoSansSC/NotoSansSC.ttf');
    await loadTestFont(
      'JetBrainsMono',
      'assets/fonts/JetBrainsMono/JetBrainsMono.ttf',
    );
    if (Platform.environment.containsKey('PIRATE_UI_CAPTURE_DIR')) {
      final iconsPath = Platform.environment['PIRATE_MATERIAL_ICONS_FONT'];
      if (iconsPath != null) await loadTestFont('MaterialIcons', iconsPath);
    }
  });

  for (final (locale, heading, guidance, filename) in const [
    (
      Locale('en'),
      'Transaction expired',
      'Check with the recipient before sending again to avoid paying twice.',
      'transaction-expiry-en',
    ),
    (
      Locale('zh', 'CN'),
      '交易已过期',
      '重新发送前请先向收款方核实，以免重复付款。',
      'transaction-expiry-zh-CN',
    ),
  ]) {
    testWidgets('${locale.languageCode} expiry warns before resending', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(440, 920);
      AppColors.syncWithTheme(Brightness.light);
      addTearDown(() => AppColors.syncWithTheme(Brightness.dark));
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(
        () => ArbTextLocalizer.instance.setLocale(
          locale.languageCode,
          countryCode: locale.countryCode,
        ),
      );
      final transaction = TxInfo(
        txid: '7a' * 32,
        timestamp: 1793450460,
        amount: -50000000000,
        fee: BigInt.from(10000),
        confirmed: false,
        expired: true,
        expiryHeight: 4200040,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activeWalletProvider.overrideWith(_NoActiveWallet.new),
            syncProgressStreamProvider.overrideWith(
              (ref) => Stream.value(null),
            ),
            syncStatusProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            locale: locale,
            supportedLocales: [locale],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: PTheme.light(),
            builder: (context, child) =>
                RepaintBoundary(key: _captureKey, child: child),
            home: TransactionDetailScreen(
              txid: transaction.txid,
              transaction: transaction,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(heading), findsOneWidget);
      expect(find.textContaining(guidance), findsOneWidget);
      expect(find.textContaining('available to spend again'), findsNothing);
      expect(tester.takeException(), isNull);

      final directory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
      if (directory != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(_captureKey),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          await Directory(directory).create(recursive: true);
          await File('$directory/$filename.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
      await tester.runAsync(() => ArbTextLocalizer.instance.setLocale('en'));
    });
  }
}
