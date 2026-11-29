import 'package:pirate_wallet/routes/app_router.dart';
import 'package:pirate_wallet/ui/organisms/p_scaffold.dart';
import 'package:pirate_wallet/ui/molecules/wallet_switcher.dart';
import 'package:pirate_wallet/ui/molecules/wallet_sync_status.dart';
import 'package:pirate_wallet/core/desktop/desktop_update_dialog.dart';
import 'package:pirate_wallet/features/legal/privacy_policy_dialog.dart';
import 'package:pirate_wallet/ui/organisms/qr_scanner_screen.dart';

import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    as frb;

import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/ffi/generated/frb_generated.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart' as native;
import 'package:pirate_wallet/features/address_book/address_book_screen.dart';
import 'package:pirate_wallet/features/address_book/address_book_detail_screen.dart';
import 'package:pirate_wallet/features/address_book/models/address_entry.dart';
import 'package:pirate_wallet/features/address_book/providers/address_book_provider.dart';
import 'package:pirate_wallet/features/keys/key_detail_screen.dart';
import 'package:pirate_wallet/features/keys/consolidate_key_screen.dart';
import 'package:pirate_wallet/features/keys/sweep_key_screen.dart';
import 'package:pirate_wallet/features/unlock/unlock_screen.dart';
import 'package:pirate_wallet/features/settings/verify_build_screen.dart';
import 'package:pirate_wallet/features/settings/screens/diagnostics_screen.dart';
import 'package:pirate_wallet/core/security/release_verification_service.dart';
import 'package:pirate_wallet/features/payment_disclosure/payment_disclosure_verifier_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/passphrase_setup_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/biometrics_screen.dart';
import 'package:pirate_wallet/features/settings/export_seed_screen.dart';
import 'package:pirate_wallet/features/settings/panic_pin_screen.dart';
import 'package:pirate_wallet/features/settings/watch_only_screen.dart';
import 'package:pirate_wallet/features/settings/screens/biometrics_screen.dart';
import 'package:pirate_wallet/features/settings/screens/passphrase_change_screen.dart';
import 'package:pirate_wallet/features/settings/screens/theme_screen.dart';
import 'package:pirate_wallet/features/settings/screens/currency_screen.dart';
import 'package:pirate_wallet/features/settings/screens/language_screen.dart';
import 'package:pirate_wallet/features/settings/screens/seed_phrase_language_screen.dart';
import 'package:pirate_wallet/features/settings/screens/swap_interface_screen.dart';
import 'package:pirate_wallet/features/settings/screens/terms_screen.dart';
import 'package:pirate_wallet/features/settings/screens/licenses_screen.dart';
import 'package:pirate_wallet/features/swap/kdf_reloaded_market_screen.dart';
import 'package:pirate_wallet/features/swap/swap_screen.dart';
import 'package:pirate_wallet/features/swap/swap_viewmodel.dart';
import 'package:pirate_wallet/features/showcase/screens/showcase_home_screen.dart';

import 'support/restored_wallet_api.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/features/receive/widgets/address_qr_widget.dart';
import 'package:pirate_wallet/ui/atoms/p_input.dart';
import 'package:pirate_wallet/core/ffi/ffi_bridge.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart'
    hide AddressInfo, NodeTestResult;
import 'package:pirate_wallet/core/providers/connection_status_provider.dart';
import 'package:pirate_wallet/core/providers/price_providers.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/core/services/address_rotation_service.dart';
import 'package:pirate_wallet/core/security/decoy_data.dart';
import 'package:pirate_wallet/core/swaps/kdf_orderbook_parser.dart';
import 'package:pirate_wallet/core/swaps/kdf_reloaded_market_providers.dart';
import 'package:pirate_wallet/core/swaps/swap_availability.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/core/swaps/swap_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/design/tokens/colors.dart';
import 'package:pirate_wallet/features/app_shell/app_shell.dart';
import 'package:pirate_wallet/features/activity/activity_screen.dart';
import 'package:pirate_wallet/features/activity/transaction_detail_screen.dart';
import 'package:pirate_wallet/features/home/home_screen.dart';
import 'package:pirate_wallet/features/keys/import_spending_key_screen.dart';
import 'package:pirate_wallet/features/keys/keys_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/backup_warning_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/birthday_picker_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/create_or_import_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/ivk_import_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/seed_confirm_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/seed_display_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/seed_import_screen.dart';
import 'package:pirate_wallet/features/onboarding/screens/welcome_screen.dart';
import 'package:pirate_wallet/features/onboarding/onboarding_flow.dart';
import 'package:pirate_wallet/features/pay/pay_screen.dart';
import 'package:pirate_wallet/features/receive/receive_screen.dart';
import 'package:pirate_wallet/features/receive/receive_viewmodel.dart';
import 'package:pirate_wallet/features/send/send_screen.dart';
import 'package:pirate_wallet/features/settings/providers/transport_providers.dart';
import 'package:pirate_wallet/features/settings/providers/preferences_providers.dart';
import 'package:pirate_wallet/features/settings/screens/birthday_height_screen.dart';
import 'package:pirate_wallet/features/settings/screens/node_settings_screen.dart';
import 'package:pirate_wallet/features/settings/screens/outbound_api_screen.dart';
import 'package:pirate_wallet/features/settings/screens/privacy_shield_screen.dart';
import 'package:pirate_wallet/features/settings/settings_screen.dart';

import 'support/tooltip_finder.dart';

const _captureBoundaryKey = ValueKey('guide-capture-boundary');

class _ActiveWallet extends ActiveWalletNotifier {
  @override
  String? build() => 'guide-wallet';
}

class _NormalMode extends DecoyModeNotifier {
  @override
  bool build() => false;
}

class _GuideOnboardingController extends OnboardingController {
  _GuideOnboardingController(this.initialState);

  final OnboardingState initialState;

  @override
  OnboardingState build() => initialState;
}

// Public orchard test vector encoded with Pirate's mainnet Ironwood prefix.
const _guideIronwoodReceiveAddress =
    'pirate13lens6t3edjt3emcnyydmr4a0h5j5689s635mw874xv7l5spd7h8vag2ltn7a9qkg67tjz3um7w';

class _GuideReceiveViewModel extends ReceiveViewModel {
  _GuideReceiveViewModel({this.error});

  final String? error;

  @override
  ReceiveState build() => ReceiveState(
    error: error,
    currentAddress: _guideIronwoodReceiveAddress,
    addressHistory: [
      AddressInfo(
        addressId: 2,
        address:
            'zs1savings6u4x8m2p9r5w3t7y0q4e8k2n6c9v3b7a5d1f8h4j0l6s2g9z5x3m7p',
        label: 'Savings',
        createdAt: DateTime(2026, 8, 28),
        diversifierIndex: 2,
        balance: BigInt.from(72500000000),
      ),
      AddressInfo(
        addressId: 1,
        address:
            'zs1payments3m8x5q2w9e6r4t7y0u1i5o8p3a6s9d2f4g7h0j5k8l1z6x9c2v4b7n',
        label: 'Payments',
        createdAt: DateTime(2026, 8, 20),
        diversifierIndex: 1,
        wasUsedForReceive: true,
      ),
    ],
    diversifierIndex: 3,
  );
}

class _DirectTunnelMode extends TunnelModeNotifier {
  @override
  TunnelMode build() => const TunnelMode.direct();
}

class _ReadyTorStatus extends TorStatusNotifier {
  @override
  TorStatusDetails build() => const TorStatusDetails(status: 'ready');
}

class _DarkThemeMode extends ThemeModeNotifier {
  @override
  AppThemeMode build() => AppThemeMode.dark;
}

class _LightThemeMode extends ThemeModeNotifier {
  @override
  AppThemeMode build() => AppThemeMode.light;
}

class _TorTransport extends TransportConfigNotifier {
  @override
  TransportConfig build() => const TransportConfig(
    mode: 'tor',
    dnsProvider: 'system',
    socks5Config: <String, String?>{},
    i2pEndpoint: 'http://5vjlbxmzx4gjfuwcot2qtfjdnxodzpe4jsw3ckx7i4maltz7j5qa.b32.i2p:9067',
    tlsPins: <Map<String, String>>[],
    torBridge: TorBridgeConfig(
      useBridges: false,
      fallbackToBridges: false,
      transport: 'snowflake',
      bridgeLines: <String>[],
      transportPath: null,
    ),
  );
}

const _walletMeta = WalletMeta(
  id: 'guide-wallet',
  name: 'My ARRR Wallet 1',
  createdAt: 1787961600,
  watchOnly: false,
  birthdayHeight: 3500000,
  networkType: 'mainnet',
);

const _guideMnemonic =
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon abandon abandon abandon '
    'abandon abandon abandon abandon abandon abandon abandon art';

final _guideTransactions = [
  TxInfo(
    txid: 'e89060e026faec5713f9fbdcb80647fc9c13815ebcdafff052d8c225545bddff',
    height: 4111812,
    timestamp: DateTime(2026, 8, 30).millisecondsSinceEpoch ~/ 1000,
    amount: 2200000000000,
    fee: BigInt.zero,
    memo: 'Treasure Chest migration',
    confirmed: true,
    expired: false,
  ),
  TxInfo(
    txid: '75f2860f6bc123de772e795ec561adb44492c87e73f2a76d204955c046f9efad',
    height: 4111020,
    timestamp: DateTime(2026, 8, 27).millisecondsSinceEpoch ~/ 1000,
    amount: -12500000000,
    fee: BigInt.from(10000),
    memo: 'Invoice 1042',
    confirmed: true,
    expired: false,
  ),
];

class _GuideActivityHistory extends ActivityHistoryNotifier {
  @override
  Future<ActivityHistoryState> build() async => ActivityHistoryState(
    transactions: List.unmodifiable(_guideTransactions),
    nextCursor: null,
  );
}

final _syncedStatus = SyncStatus(
  localHeight: BigInt.from(4111871),
  targetHeight: BigInt.from(4111871),
  percent: 100,
  eta: null,
  stage: SyncStage.complete,
  lastCheckpoint: null,
  blocksPerSecond: 0,
  notesDecrypted: BigInt.from(8),
  lastBatchMs: BigInt.zero,
);

Widget _walletApp(
  Widget child, {
  bool unlocked = true,
  bool includeReceiveState = false,
  String? receiveError,
  bool includeAppVersion = false,
  bool light = false,
  bool highContrast = false,
  double textScale = 1,
  Balance? balance,
  SyncStatus? syncStatus,
  List<WalletMeta>? wallets,
}) {
  return ProviderScope(
    overrides: [
      if (unlocked) ...[
        walletsExistProvider.overrideWith((ref) async => true),
        hasAppPassphraseProvider.overrideWith((ref) async => true),
        appUnlockedProvider.overrideWith(_ReviewUnlocked.new),
      ],
      activeWalletProvider.overrideWith(_ActiveWallet.new),
      decoyModeProvider.overrideWith(_NormalMode.new),
      activeWalletMetaProvider.overrideWithValue(_walletMeta),
      walletsProvider.overrideWith(
        (ref) async => wallets ?? const [_walletMeta],
      ),
      balanceStreamProvider.overrideWith(
        (ref) => Stream.value(
          balance ??
              Balance(
                total: BigInt.from(2247523456789),
                spendable: BigInt.from(2247523456789),
                pending: BigInt.zero,
              ),
        ),
      ),
      syncProgressStreamProvider.overrideWith(
        (ref) => Stream.value(syncStatus ?? _syncedStatus),
      ),
      syncStatusProvider.overrideWith(
        (ref) async => syncStatus ?? _syncedStatus,
      ),
      transactionsProvider.overrideWith((ref) async => _guideTransactions),
      activityHistoryProvider.overrideWith(_GuideActivityHistory.new),
      transactionStreamProvider.overrideWith((ref) => const Stream.empty()),
      transactionWatcherProvider.overrideWith((ref) {}),
      syncCompletionWatcherProvider.overrideWith((ref) {}),
      autoRotationWatcherProvider.overrideWith((ref) {}),
      syncCompletionRotationWatcherProvider.overrideWith((ref) {}),
      walletInitRotationWatcherProvider.overrideWith((ref) {}),
      kdfSwapWarmupProvider.overrideWith((ref) {}),
      appThemeModeProvider.overrideWith(
        light ? _LightThemeMode.new : _DarkThemeMode.new,
      ),
      // Representative fixture quote, never a live market-price assertion.
      arrrPriceQuoteProvider.overrideWith(
        (ref) => Stream.value(
          ArrrPriceQuote(
            currency: CurrencyPreference.usd,
            pricePerArrr: 0.25,
            fetchedAt: DateTime(2026, 9, 8),
            source: ArrrPriceSource.coingecko,
          ),
        ),
      ),
      decoySyncHeightProvider.overrideWith((ref) async => 0),
      tunnelModeProvider.overrideWith(_DirectTunnelMode.new),
      torStatusProvider.overrideWith(_ReadyTorStatus.new),
      transportConfigProvider.overrideWith(_TorTransport.new),
      connectionStatusLevelProvider.overrideWithValue(
        ConnectionStatusLevel.secure,
      ),
      lightdEndpointConfigProvider.overrideWith(
        (ref) async =>
            const LightdEndpointConfig(url: 'https://lightd1.pirate.black:443'),
      ),
      if (includeReceiveState)
        receiveViewModelProvider.overrideWith(
          () => _GuideReceiveViewModel(error: receiveError),
        ),
      if (includeAppVersion)
        appVersionProvider.overrideWith((ref) async => 'v1.2.6'),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: light
          ? PTheme.light(highContrast: highContrast)
          : PTheme.dark(highContrast: highContrast),
      builder: (context, child) {
        final palette = AppColors.of(context);
        AppColors.syncWithTheme(
          Theme.of(context).brightness,
          light: light ? palette : null,
          dark: light ? null : palette,
        );
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: RepaintBoundary(key: _captureBoundaryKey, child: child),
    ),
  );
}

Widget _app(Widget child) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PTheme.dark(),
      home: RepaintBoundary(key: _captureBoundaryKey, child: child),
    ),
  );
}

Widget _onboardingApp(Widget child, OnboardingState state) {
  return ProviderScope(
    overrides: [
      onboardingControllerProvider.overrideWith(
        () => _GuideOnboardingController(state),
      ),
      walletsProvider.overrideWith((ref) async => const <WalletMeta>[]),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: PTheme.dark(),
      home: RepaintBoundary(key: _captureBoundaryKey, child: child),
    ),
  );
}

Future<void> _capture(
  WidgetTester tester, {
  required Size size,
  required String filename,
  required Widget widget,
  double devicePixelRatio = 1,
  TargetPlatform platform = TargetPlatform.android,
  Future<void> Function(WidgetTester tester)? interact,
  bool captureOverlay = false,
  bool allowKnownBaselineOverflow = false,
  void Function(WidgetTester)? verify,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  PScaffold.debugShowDesktopTitleBar = platform == TargetPlatform.windows;
  tester.view.physicalSize = size * devicePixelRatio;
  tester.view.devicePixelRatio = devicePixelRatio;
  await tester.pumpWidget(widget);
  // Real asset decoding runs outside fake time. Without this, a fast capture
  // can omit the brand mark even though production displays it correctly.
  final assetImages = tester.widgetList<Image>(find.byType(Image)).toList();
  if (assetImages.isNotEmpty) {
    final imageContext = tester.element(find.byType(Image).first);
    await tester.runAsync(() async {
      for (final image in assetImages) {
        await precacheImage(image.image, imageContext);
      }
    });
  }
  await tester.pump(const Duration(milliseconds: 900));
  // Let short data-arrival transitions finish before taking a still image.
  await tester.pump(const Duration(milliseconds: 250));
  if (interact != null) {
    await interact(tester);
    await tester.pumpAndSettle();
  }
  verify?.call(tester);

  final outputDirectory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
  final path = outputDirectory == null || outputDirectory.isEmpty
      ? null
      : '$outputDirectory${Platform.pathSeparator}$filename';
  if (path != null) {
    await expectLater(
      captureOverlay
          ? find.byType(Overlay).first
          : find.byKey(_captureBoundaryKey),
      matchesGoldenFile(Uri.file(path)),
    );
  }
  // Exercise the whole page in CI too, not only its initial viewport. Saving
  // the extra images remains opt-in so ordinary tests create no files.
  if (!captureOverlay) {
    final candidates =
        tester
            .stateList<ScrollableState>(find.byType(Scrollable))
            .where(
              (state) =>
                  state.position.hasContentDimensions &&
                  state.position.maxScrollExtent > 32 &&
                  state.position.viewportDimension > 100 &&
                  (state.axisDirection == AxisDirection.down ||
                      state.axisDirection == AxisDirection.up),
            )
            .toList()
          ..sort(
            (a, b) => b.position.viewportDimension.compareTo(
              a.position.viewportDimension,
            ),
          );
    if (candidates.isNotEmpty) {
      final position = candidates.first.position;
      for (final fraction in [0.5, 1.0]) {
        position.jumpTo(position.maxScrollExtent * fraction);
        await tester.pump(const Duration(milliseconds: 250));
        // Lazy lists initially estimate their extent from the visible items.
        // A tall first item can overestimate the unseen tail. Re-target using
        // the measured extent rather than photographing empty overscroll.
        for (var attempt = 0; attempt < 3 && position.outOfRange; attempt++) {
          position.jumpTo(position.maxScrollExtent * fraction);
          await tester.pump(const Duration(milliseconds: 250));
        }
        await tester.pump();
        final suffix = fraction == 1 ? 'bottom' : 'middle';
        if (path != null &&
            Platform.environment['STASHI_CAPTURE_SCROLL_EXTENTS'] == 'true') {
          await expectLater(
            find.byKey(_captureBoundaryKey),
            matchesGoldenFile(
              Uri.file(path.replaceFirst(RegExp(r'\.png$'), '-$suffix.png')),
            ),
          );
        }
      }
    }
  }

  final exception = tester.takeException();
  if (allowKnownBaselineOverflow && exception != null) {
    expect(exception.toString(), contains('overflowed'));
  } else {
    expect(exception, isNull);
  }
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
  PScaffold.debugShowDesktopTitleBar = false;
  debugDefaultTargetPlatformOverride = null;
  AppColors.syncWithTheme(Brightness.dark);
  tester.view.reset();
}

Future<void> _captureWelcome(
  WidgetTester tester, {
  required Size size,
  required String filename,
  required TargetPlatform platform,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  PScaffold.debugShowDesktopTitleBar = platform == TargetPlatform.windows;
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final router = GoRouter(
    initialLocation: '/onboarding/welcome',
    routes: [
      GoRoute(
        path: '/onboarding/welcome',
        builder: (context, state) => const WelcomeScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: PTheme.dark(),
        routerConfig: router,
        builder: (context, child) => RepaintBoundary(
          key: _captureBoundaryKey,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    ),
  );
  await tester.runAsync(() async {
    await precacheImage(
      const AssetImage('assets/icons/stashi-wallet-logo.png'),
      tester.element(find.byType(WelcomeScreen)),
    );
  });
  await tester.pumpAndSettle();

  final logo = find.byWidgetPredicate(
    (widget) =>
        widget is Image &&
        widget.image is AssetImage &&
        (widget.image as AssetImage).assetName ==
            'assets/icons/stashi-wallet-logo.png',
  );
  expect(logo, findsOneWidget);
  expect(tester.getSize(logo).isEmpty, isFalse);
  final logoTopLeft = tester.getTopLeft(logo);
  expect(logoTopLeft.dx, greaterThanOrEqualTo(0));
  expect(logoTopLeft.dy, greaterThanOrEqualTo(0));
  expect(logoTopLeft.dx, lessThan(size.width));
  expect(logoTopLeft.dy, lessThan(size.height));

  final outputDirectory = Platform.environment['PIRATE_UI_CAPTURE_DIR'];
  if (outputDirectory != null && outputDirectory.isNotEmpty) {
    final path = '$outputDirectory${Platform.pathSeparator}$filename';
    await expectLater(
      find.byKey(_captureBoundaryKey),
      matchesGoldenFile(Uri.file(path)),
    );
  }
  expect(tester.takeException(), isNull);
  router.dispose();
  await tester.pumpWidget(const SizedBox.shrink());
  PScaffold.debugShowDesktopTitleBar = false;
  debugDefaultTargetPlatformOverride = null;
  tester.view.reset();
}

class _ReviewUnlocked extends AppUnlockedNotifier {
  @override
  bool build() => true;
}

class _ReviewRoutes extends ConsumerStatefulWidget {
  const _ReviewRoutes();
  @override
  ConsumerState<_ReviewRoutes> createState() => _ReviewRoutesState();
}

class _ReviewRoutesState extends ConsumerState<_ReviewRoutes> {
  late final GoRouter _router;
  @override
  void initState() {
    super.initState();
    _router = ref.read(appRouterProvider);
    _router.go('/settings/address-book');
  }

  @override
  Widget build(BuildContext context) =>
      MaterialApp.router(theme: PTheme.dark(), routerConfig: _router);
}

void main() {
  testWidgets(
    'address book Send preserves amount focus while Android keyboard opens',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      RustLib.initMock(api: _ReviewApi());
      addTearDown(RustLib.dispose);
      await tester.pumpWidget(
        _walletApp(const _ReviewRoutes(), unlocked: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alex'));
      await tester.pumpAndSettle();
      final send = find.text('Send to This Address');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(find.byType(SendScreen), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        'zs1samplecontactaddressnotforpayments',
      );
      final amount = find.descendant(
        of: find.widgetWithText(PInput, 'Amount (ARRR)'),
        matching: find.byType(TextField),
      );
      await tester.ensureVisible(amount);
      await tester.tap(amount);
      await tester.pump();
      final focus = tester.widget<TextField>(amount).focusNode!;
      expect(focus.hasFocus, isTrue);
      // Android resizes the form as the IME opens. Do not use enterText here:
      // it would refocus a replacement field and hide this regression.
      for (final inset in [150.0, 320.0, 360.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(amount).focusNode, same(focus));
        expect(focus.hasFocus, isTrue);
      }
      tester.testTextInput.enterText('0.25');
      await tester.pump();
      expect(tester.widget<TextField>(amount).controller!.text, '0.25');
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(amount).focusNode, same(focus));
      expect(tester.widget<TextField>(amount).controller!.text, '0.25');
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'contact picker fills only the chosen recipient and preserves amounts',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      RustLib.initMock(api: _ReviewApi());
      addTearDown(RustLib.dispose);
      await tester.pumpWidget(_walletApp(const SendScreen()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '10');
      await tester.ensureVisible(find.text('Add recipient'));
      await tester.tap(find.text('Add recipient'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(3), '3');
      final picker = findMaterialTooltip('Address Book').last;
      await tester.ensureVisible(picker);
      await tester.pumpAndSettle();
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Alex'));
      await tester.pumpAndSettle();
      final fields = tester
          .widgetList<TextField>(find.byType(TextField))
          .toList();
      expect(fields[0].controller!.text, isEmpty);
      expect(fields[1].controller!.text, '10');
      expect(
        fields[2].controller!.text,
        'zs1samplecontactaddressnotforpayments',
      );
      expect(fields[3].controller!.text, '3');
      expect(tester.takeException(), isNull);
    },
  );
  _registerReviewCaptures();
  _registerQualityCaptures();
  _registerUtilityCaptures();
  _registerPaymentQualityCaptures();
  _registerFinishingCaptures();
  _registerViewportCaptures();
  testWidgets('send review stays reachable above keyboard', (tester) async {
    addTearDown(tester.view.reset);
    RustLib.initMock(api: _ReviewApi());
    addTearDown(RustLib.dispose);
    await _capture(
      tester,
      size: const Size(320, 640),
      filename: 'send-keyboard-phone.png',
      widget: _walletApp(const SendScreen()),
      interact: (tester) async {
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pump();
        await tester.enterText(find.byType(TextField).at(1), '10');
        await tester.scrollUntilVisible(
          find.text('Review transaction'),
          180,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Review transaction').hitTestable(), findsOneWidget);
      },
    );
  });

  testWidgets('captures send review states', (tester) async {
    RustLib.initMock(api: _ReviewApi());
    addTearDown(RustLib.dispose);
    for (final desktop in [false, true]) {
      await _capture(
        tester,
        size: desktop ? const Size(1280, 900) : const Size(390, 844),
        filename: 'send-review-${desktop ? 'desktop' : 'phone'}.png',
        platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
        widget: _walletApp(const SendScreen()),
        interact: (tester) async {
          final fields = find.byType(TextField);
          await tester.enterText(
            fields.at(0),
            'zs1stashi9x4y0ku3z7g5m2r8e6p0q4w7t9n3c5v8b2x6a0s4d7f9h3j5k8l2p6q0w4e7r9t',
          );
          await tester.enterText(fields.at(1), '12345.12345678');
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.ensureVisible(find.text('Review transaction'));
          await tester.tap(find.text('Review transaction'));
          await tester.pumpAndSettle();
          expect(find.text('Unlock to send'), findsOneWidget);
        },
      );
    }
  });

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/local_auth'),
          (call) async {
            if (call.method == 'getAvailableBiometrics') {
              return <String>[];
            }
            return false;
          },
        );

    final inter = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter/Inter.ttf'));
    await inter.load();
    for (final family in [
      'NotoSans',
      'NotoSansSymbols2',
      'NotoSansArabic',
      'NotoSansDevanagari',
      'NotoSansSC',
      'NotoSansJP',
      'NotoSansKR',
    ]) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$family/$family.ttf'))).load();
    }
    final sora = FontLoader('Sora')
      ..addFont(rootBundle.load('assets/fonts/Sora/Sora.ttf'));
    await sora.load();
    final monospace = FontLoader(
      'JetBrainsMono',
    )..addFont(rootBundle.load('assets/fonts/JetBrainsMono/JetBrainsMono.ttf'));
    await monospace.load();
    final systemMono = FontLoader(
      'monospace',
    )..addFont(rootBundle.load('assets/fonts/JetBrainsMono/JetBrainsMono.ttf'));
    await systemMono.load();

    final materialIconsPath =
        Platform.environment['PIRATE_MATERIAL_ICONS_FONT'];
    // Fail instead of silently rendering missing-glyph squares in screenshots.
    final materialIcons = FontLoader('MaterialIcons')
      ..addFont(
        materialIconsPath == null
            ? rootBundle.load('fonts/MaterialIcons-Regular.otf')
            : File(materialIconsPath).readAsBytes().then(ByteData.sublistView),
      );
    await materialIcons.load();
  });

  tearDown(() {
    PScaffold.debugShowDesktopTitleBar = false;
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/local_auth'),
          null,
        );
  });

  testWidgets('captures changed wallet pages in light mode', (tester) async {
    for (final desktop in [false, true]) {
      final suffix = desktop ? 'desktop' : 'phone';
      final size = desktop ? const Size(1280, 900) : const Size(390, 844);
      final platform = desktop
          ? TargetPlatform.windows
          : TargetPlatform.android;
      final pages = <String, Widget>{
        'home': const AppShell(
          location: '/home',
          child: HomeScreen(useScaffold: false),
        ),
        'activity': const AppShell(
          location: '/activity',
          child: ActivityScreen(useScaffold: false),
        ),
        'receive': const ReceiveScreen(),
        'spending-key-import': const ImportSpendingKeyScreen(),
      };
      for (final page in pages.entries) {
        await _capture(
          tester,
          size: size,
          filename: '${page.key}-$suffix-light.png',
          widget: _walletApp(
            page.value,
            light: true,
            includeReceiveState: page.key == 'receive',
          ),
          platform: platform,
          verify: (tester) {
            expect(
              AppColors.backgroundBase,
              PTheme.light().scaffoldBackgroundColor,
            );
            if (page.key == 'home') {
              expect(find.text(r'USD $5,618.81'), findsOneWidget);
            }
          },
        );
      }
    }
  });

  testWidgets(
    'captures pending funds and active sync with full balance content',
    (tester) async {
      final scanning = SyncStatus(
        localHeight: BigInt.from(4000000),
        targetHeight: BigInt.from(4111871),
        percent: 97.28,
        eta: BigInt.from(54),
        stage: SyncStage.notes,
        lastCheckpoint: null,
        blocksPerSecond: 2048,
        notesDecrypted: BigInt.from(120),
        lastBatchMs: BigInt.from(40),
      );
      for (final desktop in [false, true]) {
        await _capture(
          tester,
          size: desktop ? const Size(1280, 900) : const Size(390, 844),
          filename: desktop
              ? 'home-pending-desktop.png'
              : 'home-pending-phone.png',
          widget: _walletApp(
            const AppShell(
              location: '/home',
              child: HomeScreen(useScaffold: false),
            ),
            balance: Balance(
              total: BigInt.from(2247523456789),
              spendable: BigInt.from(2246523456789),
              pending: BigInt.from(1000000000),
            ),
            syncStatus: scanning,
          ),
          platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
          verify: (tester) {
            expect(find.text(r'USD $5,618.81'), findsOneWidget);
            expect(find.text('Pending: 10.00000000 ARRR'), findsOneWidget);
            expect(find.text('97.3%'), findsOneWidget);
          },
        );
      }
    },
  );

  testWidgets('captures receive request and verifies its complete QR payload', (
    tester,
  ) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'receive-request-phone.png',
      widget: _walletApp(const ReceiveScreen(), includeReceiveState: true),
      interact: (tester) async {
        await tester.tap(find.text('Payment request (optional)'));
        await tester.pumpAndSettle();
        Finder field(String label) => find.descendant(
          of: find.widgetWithText(PInput, label),
          matching: find.byType(TextField),
        );
        await tester.enterText(field('Amount'), '1.23456789');
        await tester.enterText(field('Memo (optional)'), 'Invoice 1042');
        await tester.pumpAndSettle();
        final uri = Uri.parse(
          tester.widget<AddressQRWidget>(find.byType(AddressQRWidget)).qrData!,
        );
        expect(uri.scheme, 'pirate');
        expect(uri.path, _guideIronwoodReceiveAddress);
        expect(uri.queryParameters, {
          'amount': '1.23456789',
          'memo': 'Invoice 1042',
        });
        await tester.ensureVisible(find.text('Clear request'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Clear request'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Payment request (optional)'),
          -250,
          scrollable: find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        // The sliver can dispose an offscreen request section after its clear
        // action shrinks it. Reopen it if it was rebuilt in its collapsed state.
        if (field('Amount').evaluate().isEmpty) {
          await tester.tap(find.text('Payment request (optional)'));
          await tester.pumpAndSettle();
        }
        expect(
          tester.widget<TextField>(field('Amount')).controller!.text,
          isEmpty,
        );
        expect(
          tester.widget<TextField>(field('Memo (optional)')).controller!.text,
          isEmpty,
        );
        await tester.enterText(field('Amount'), '1.23456789');
        await tester.enterText(field('Memo (optional)'), 'Invoice 1042');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.ensureVisible(find.text('Payment request (optional)'));
        // Leave breathing room below the fixed app bar in the review capture.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 64));
      },
    );
  });

  testWidgets('captures onboarding on phone and desktop', (tester) async {
    await _captureWelcome(
      tester,
      size: const Size(1280, 900),
      filename: 'welcome-desktop.png',
      platform: TargetPlatform.windows,
    );
    await _captureWelcome(
      tester,
      size: const Size(390, 844),
      filename: 'welcome-phone.png',
      platform: TargetPlatform.android,
    );
  });

  testWidgets('captures home on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'home-phone.png',
      widget: _walletApp(
        const AppShell(
          location: '/home',
          child: HomeScreen(useScaffold: false),
        ),
      ),
      verify: (tester) => expect(find.text(r'USD $5,618.81'), findsOneWidget),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'home-desktop.png',
      widget: _walletApp(
        const AppShell(
          location: '/home',
          child: HomeScreen(useScaffold: false),
        ),
      ),
      verify: (tester) => expect(find.text(r'USD $5,618.81'), findsOneWidget),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures wallet hub on phone and desktop', (tester) async {
    final sheet = PaySheet(
      onSend: () {},
      onReceive: () {},
      onVerify: () {},
      onSwap: () {},
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'pay-phone.png',
      widget: _app(Scaffold(body: sheet)),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'pay-desktop.png',
      widget: _app(
        Scaffold(
          body: Center(child: SizedBox(width: 780, child: sheet)),
        ),
      ),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures the read-only Reloaded market', (tester) async {
    final book = parseKdfOrderbook({
      'asks': [
        {'price': '0.002501', 'base_max_volume': '155'},
        {'price': '0.002505', 'base_max_volume': '480'},
        {'price': '0.002512', 'base_max_volume': '310'},
        {'price': '0.002521', 'base_max_volume': '1220'},
        {'price': '0.002537', 'base_max_volume': '765'},
        {'price': '0.002552', 'base_max_volume': '1100'},
      ],
      'bids': [
        {'price': '0.002493', 'base_max_volume': '325'},
        {'price': '0.002490', 'base_max_volume': '710'},
        {'price': '0.002483', 'base_max_volume': '495'},
        {'price': '0.002475', 'base_max_volume': '610'},
        {'price': '0.002460', 'base_max_volume': '1190'},
        {'price': '0.002447', 'base_max_volume': '865'},
      ],
    });
    for (final (size, textScale, file) in [
      (const Size(1440, 960), 1.0, 'reloaded-market-desktop.png'),
      (const Size(680, 860), 1.35, 'reloaded-market-compact.png'),
    ]) {
      await _capture(
        tester,
        size: size,
        filename: file,
        platform: TargetPlatform.windows,
        widget: _walletApp(
          ProviderScope(
            overrides: [
              kdfReloadedBlockReasonProvider.overrideWithValue(null),
              kdfReloadedMarketProvider(SwapPair.arrrLtc).overrideWith(
                (ref) async => (book: book, updatedAt: DateTime.now()),
              ),
            ],
            child: const KdfReloadedMarketScreen(),
          ),
          includeAppVersion: true,
          textScale: textScale,
        ),
        verify: (tester) {
          expect(find.text('View only'), findsOneWidget);
          expect(find.text('Order book'), findsOneWidget);
          expect(find.text('Price (LTC)'), findsOneWidget);
          expect(find.text('Buy ARRR'), findsNothing);
          expect(find.text('Sell ARRR'), findsNothing);
          expect(find.text('Deposit'), findsNothing);
        },
      );
    }
  });

  testWidgets('captures the Reloaded beta entry points', (tester) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final reloadedPreviewEnabled = kKdfReloadedPreviewEnabled;
    debugDefaultTargetPlatformOverride = previousPlatform;
    if (!reloadedPreviewEnabled) return;
    for (final (file, widget) in [
      ('reloaded-wallets.png', const PayScreen()),
      (
        'reloaded-wallet-tools.png',
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 540,
              child: PaySheet(
                onSend: () {},
                onReceive: () {},
                onVerify: () {},
                onSwap: () {},
              ),
            ),
          ),
        ),
      ),
    ]) {
      await _capture(
        tester,
        size: const Size(1280, 850),
        filename: file,
        widget: _walletApp(widget, includeAppVersion: true),
        platform: TargetPlatform.windows,
        verify: (tester) =>
            expect(find.text('Browse swap markets'), findsOneWidget),
      );
    }
  });

  testWidgets('captures send on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'send-phone.png',
      widget: _walletApp(const SendScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'send-desktop.png',
      widget: _walletApp(const SendScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures receive on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'receive-phone.png',
      widget: _walletApp(const ReceiveScreen(), includeReceiveState: true),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'receive-desktop.png',
      widget: _walletApp(const ReceiveScreen(), includeReceiveState: true),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures key management on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'keys-phone.png',
      widget: _walletApp(
        KeyManagementScreen(keyLoader: (_) async => DecoyData.keyGroups()),
      ),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'keys-desktop.png',
      widget: _walletApp(
        KeyManagementScreen(keyLoader: (_) async => DecoyData.keyGroups()),
      ),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures network privacy on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'network-privacy-phone.png',
      widget: _walletApp(const PrivacyShieldScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'network-privacy-desktop.png',
      widget: _walletApp(const PrivacyShieldScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures settings on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'settings-phone.png',
      widget: _walletApp(const SettingsScreen(), includeAppVersion: true),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'settings-desktop.png',
      widget: _walletApp(const SettingsScreen(), includeAppVersion: true),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures wallet setup choices on phone and desktop', (
    tester,
  ) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'setup-choices-phone.png',
      widget: _app(const CreateOrImportScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'setup-choices-desktop.png',
      widget: _app(const CreateOrImportScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures seed import on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'seed-import-phone.png',
      widget: _app(const SeedImportScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'seed-import-desktop.png',
      widget: _app(const SeedImportScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures backup warning on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'backup-warning-phone.png',
      widget: _app(const BackupWarningScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'backup-warning-desktop.png',
      widget: _app(const BackupWarningScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures recovery phrase language on phone and desktop', (
    tester,
  ) async {
    const state = OnboardingState(
      currentStep: OnboardingStep.seedDisplay,
      mode: OnboardingMode.create,
      mnemonic: _guideMnemonic,
      mnemonicLanguage: MnemonicLanguage.english,
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'seed-display-phone.png',
      widget: _onboardingApp(const SeedDisplayScreen(), state),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'seed-display-desktop.png',
      widget: _onboardingApp(const SeedDisplayScreen(), state),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures wallet naming and seed confirmation', (tester) async {
    const state = OnboardingState(
      currentStep: OnboardingStep.seedConfirm,
      mode: OnboardingMode.create,
      mnemonic: _guideMnemonic,
      mnemonicLanguage: MnemonicLanguage.english,
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'seed-confirm-phone.png',
      widget: _onboardingApp(const SeedConfirmScreen(), state),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'seed-confirm-desktop.png',
      widget: _onboardingApp(const SeedConfirmScreen(), state),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures restore naming and birthday selection', (tester) async {
    const state = OnboardingState(
      currentStep: OnboardingStep.birthdayPicker,
      mode: OnboardingMode.import,
      mnemonic: _guideMnemonic,
      mnemonicLanguage: MnemonicLanguage.english,
      passphrase: 'local-only-test-passphrase',
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'wallet-birthday-phone.png',
      widget: _onboardingApp(const BirthdayPickerScreen(), state),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'wallet-birthday-desktop.png',
      widget: _onboardingApp(const BirthdayPickerScreen(), state),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures compact Ubuntu laptop layouts', (tester) async {
    await _capture(
      tester,
      size: const Size(1097, 706),
      filename: 'home-laptop.png',
      widget: _walletApp(
        const AppShell(
          location: '/home',
          child: HomeScreen(useScaffold: false),
        ),
      ),
      platform: TargetPlatform.linux,
    );
    await _capture(
      tester,
      size: const Size(1097, 706),
      filename: 'wallets-laptop.png',
      widget: _walletApp(
        const AppShell(location: '/pay', child: PayScreen(useScaffold: false)),
      ),
      platform: TargetPlatform.linux,
    );
  });

  testWidgets('captures activity on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'activity-phone.png',
      widget: _walletApp(
        const AppShell(
          location: '/activity',
          child: ActivityScreen(useScaffold: false),
        ),
      ),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'activity-desktop.png',
      widget: _walletApp(
        const AppShell(
          location: '/activity',
          child: ActivityScreen(useScaffold: false),
        ),
      ),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures transaction details on phone and desktop', (
    tester,
  ) async {
    final details = TransactionDetailScreen(
      txid: _guideTransactions.first.txid,
      transaction: _guideTransactions.first,
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'transaction-details-phone.png',
      widget: _walletApp(details),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'transaction-details-desktop.png',
      widget: _walletApp(details),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures seed account help on phone and desktop', (
    tester,
  ) async {
    Future<void> openHelp(WidgetTester tester) async {
      await tester.tap(find.text('How seed accounts work'));
    }

    Widget keys() => _walletApp(
      KeyManagementScreen(keyLoader: (_) async => DecoyData.keyGroups()),
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'seed-account-help-phone.png',
      widget: keys(),
      interact: openHelp,
      captureOverlay: true,
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'seed-account-help-desktop.png',
      widget: keys(),
      platform: TargetPlatform.windows,
      interact: openHelp,
      captureOverlay: true,
    );
  });

  testWidgets('an open Keys page shows an account recovered by rescan', (
    tester,
  ) async {
    var recovered = false;
    KeyGroupInfo seedAccount(int index) => KeyGroupInfo(
      id: index + 1,
      keyType: KeyTypeInfo.seed,
      seedAccountIndex: index,
      spendable: true,
      hasSapling: true,
      hasIronwood: true,
      birthdayHeight: 3800000,
      createdAt: 1,
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'seed-account-recovered-desktop.png',
      platform: TargetPlatform.windows,
      widget: _walletApp(
        KeyManagementScreen(
          keyLoader: (_) async => [
            seedAccount(0),
            if (recovered) seedAccount(4),
          ],
        ),
      ),
      interact: (tester) async {
        expect(find.text('Seed account 4'), findsNothing);
        recovered = true;
        await tester.pump(const Duration(seconds: 5));
      },
      verify: (_) => expect(find.text('Seed account 4'), findsOneWidget),
    );
  });

  testWidgets('archives and restores a secondary seed account', (tester) async {
    var isArchived = false;
    var mutations = 0;
    KeyGroupInfo seedAccount(int index) => KeyGroupInfo(
      id: index + 1,
      keyType: KeyTypeInfo.seed,
      seedAccountIndex: index,
      archivedAtHeight: index == 9 && isArchived ? 4200000 : null,
      spendable: true,
      hasSapling: true,
      hasIronwood: true,
      birthdayHeight: 3800000,
      createdAt: 1,
    );

    await _capture(
      tester,
      size: const Size(1280, 960),
      filename: 'archived-seed-account-desktop.png',
      platform: TargetPlatform.windows,
      widget: _walletApp(
        ProviderScope(
          overrides: [
            setSeedKeyGroupArchivedProvider.overrideWithValue(({
              required walletId,
              required keyId,
              required archived,
            }) async {
              expect(keyId, 10);
              expect(archived, mutations.isEven);
              mutations += 1;
              isArchived = archived;
            }),
          ],
          child: KeyManagementScreen(
            keyLoader: (_) async => [seedAccount(0), seedAccount(9)],
          ),
        ),
      ),
      interact: (tester) async {
        Future<void> archiveAccount() async {
          expect(find.byTooltip('Account actions'), findsOneWidget);
          await tester.tap(find.byTooltip('Account actions'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Archive'));
          await tester.pumpAndSettle();
          expect(find.text('Archived seed accounts'), findsOneWidget);
          if (find.text('Restore').evaluate().isEmpty) {
            expect(find.text('Seed account 9'), findsNothing);
            await tester.tap(find.text('Archived seed accounts'));
            await tester.pumpAndSettle();
          }
          expect(find.text('Seed account 9'), findsOneWidget);
        }

        await archiveAccount();
        await tester.tap(find.text('Restore'));
        await tester.pumpAndSettle();
        expect(find.text('Archived seed accounts'), findsNothing);
        expect(find.text('Seed account 9'), findsOneWidget);
        await archiveAccount();
        expect(mutations, 3);
      },
      verify: (_) {
        expect(find.text('Restore'), findsOneWidget);
        expect(find.text('Next account #10'), findsOneWidget);
      },
    );
  });

  testWidgets('captures spending-key import on phone and desktop', (
    tester,
  ) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'spending-key-import-phone.png',
      widget: _walletApp(const ImportSpendingKeyScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'spending-key-import-desktop.png',
      widget: _walletApp(const ImportSpendingKeyScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures view-only wallet fields on mobile and desktop', (
    tester,
  ) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'view-only-wallet-mobile.png',
      widget: _walletApp(const ViewingKeysImportScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'view-only-wallet-desktop.png',
      widget: _walletApp(const ViewingKeysImportScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures viewing-key import on mobile and desktop', (
    tester,
  ) async {
    Future<void> openViewingKeyImport(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Viewing Key'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Viewing Key'));
    }

    Widget keys() => _walletApp(
      KeyManagementScreen(keyLoader: (_) async => DecoyData.keyGroups()),
    );
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'viewing-key-import-mobile.png',
      widget: keys(),
      interact: openViewingKeyImport,
      captureOverlay: true,
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'viewing-key-import-desktop.png',
      widget: keys(),
      platform: TargetPlatform.windows,
      interact: openViewingKeyImport,
      captureOverlay: true,
    );
  });

  testWidgets('captures node selection on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'node-selection-phone.png',
      widget: _walletApp(const NodeSettingsScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'node-selection-desktop.png',
      widget: _walletApp(const NodeSettingsScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures outbound API controls on phone and desktop', (
    tester,
  ) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'outbound-apis-phone.png',
      widget: _walletApp(const OutboundApiScreen()),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'outbound-apis-desktop.png',
      widget: _walletApp(const OutboundApiScreen()),
      platform: TargetPlatform.windows,
    );
  });

  testWidgets('captures birthday height on phone and desktop', (tester) async {
    await _capture(
      tester,
      size: const Size(390, 844),
      filename: 'birthday-height-phone.png',
      widget: _walletApp(BirthdayHeightScreen(nodeTester: _guideNodeTester)),
    );
    await _capture(
      tester,
      size: const Size(1280, 900),
      filename: 'birthday-height-desktop.png',
      widget: _walletApp(BirthdayHeightScreen(nodeTester: _guideNodeTester)),
      platform: TargetPlatform.windows,
    );
  });
}

// Render the real shell, rather than an isolated page, so navigation chrome and
// its consumed width participate in every responsive-layout regression check.
// Sizes are logical pixels; separate pixel-ratio cases exercise display scaling
// without accidentally shrinking the logical window under test.
final _viewportTransactions = [
  ..._guideTransactions,
  for (var index = 0; index < 8; index++)
    TxInfo(
      txid: 'viewport-only-transaction-$index',
      height: 4100000 - index,
      timestamp: DateTime(2026, 8, 25 - index).millisecondsSinceEpoch ~/ 1000,
      amount: index.isEven ? 123456789 : -94293752,
      fee: index.isEven ? BigInt.zero : BigInt.from(10000),
      memo: index.isEven ? 'Visual review fixture' : null,
      confirmed: true,
      expired: false,
    ),
];

class _ViewportActivityHistory extends ActivityHistoryNotifier {
  @override
  Future<ActivityHistoryState> build() async => ActivityHistoryState(
    transactions: List.unmodifiable(_viewportTransactions),
    nextCursor: null,
  );
}

void _registerViewportCaptures() {
  const variants = [
    (
      name: 'windows-minimum',
      platform: TargetPlatform.windows,
      size: Size(960, 600),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'windows-restored',
      platform: TargetPlatform.windows,
      size: Size(1165, 707),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'windows-maximised',
      platform: TargetPlatform.windows,
      size: Size(1706, 1019),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'windows-wide',
      platform: TargetPlatform.windows,
      size: Size(2560, 1440),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'android-tablet-portrait',
      platform: TargetPlatform.android,
      size: Size(800, 1280),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'android-tablet-landscape',
      platform: TargetPlatform.android,
      size: Size(1280, 800),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'ios-tablet-portrait',
      platform: TargetPlatform.iOS,
      size: Size(800, 1280),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'ios-tablet-landscape',
      platform: TargetPlatform.iOS,
      size: Size(1280, 800),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'android-small',
      platform: TargetPlatform.android,
      size: Size(320, 568),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'android-portrait',
      platform: TargetPlatform.android,
      size: Size(390, 844),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'android-landscape',
      platform: TargetPlatform.android,
      size: Size(844, 390),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'android-narrow-160',
      platform: TargetPlatform.android,
      size: Size(320, 844),
      scale: 1.6,
      ratio: 1.0,
    ),
    (
      name: 'android-narrow-200',
      platform: TargetPlatform.android,
      size: Size(320, 844),
      scale: 2.0,
      ratio: 1.0,
    ),
    (
      name: 'android-portrait-200',
      platform: TargetPlatform.android,
      size: Size(390, 844),
      scale: 2.0,
      ratio: 1.0,
    ),
    (
      name: 'android-small-200',
      platform: TargetPlatform.android,
      size: Size(320, 568),
      scale: 2.0,
      ratio: 1.0,
    ),
    (
      name: 'android-landscape-200',
      platform: TargetPlatform.android,
      size: Size(844, 390),
      scale: 2.0,
      ratio: 1.0,
    ),
    (
      name: 'ios-retina-200',
      platform: TargetPlatform.iOS,
      size: Size(390, 844),
      scale: 2.0,
      ratio: 2.0,
    ),
    (
      name: 'linux-handset',
      platform: TargetPlatform.linux,
      size: Size(390, 844),
      scale: 1.0,
      ratio: 1.0,
    ),
    (
      name: 'windows-125',
      platform: TargetPlatform.windows,
      size: Size(1165, 707),
      scale: 1.0,
      ratio: 1.25,
    ),
    (
      name: 'windows-150',
      platform: TargetPlatform.windows,
      size: Size(1706, 1019),
      scale: 1.0,
      ratio: 1.5,
    ),
    (
      name: 'ios-retina',
      platform: TargetPlatform.iOS,
      size: Size(390, 844),
      scale: 1.0,
      ratio: 2.0,
    ),
  ];
  const pages = [
    (name: 'home', location: '/home', child: HomeScreen(useScaffold: false)),
    (name: 'wallets', location: '/pay', child: PayScreen(useScaffold: false)),
    (
      name: 'activity',
      location: '/activity',
      child: ActivityScreen(useScaffold: false),
    ),
    (
      name: 'settings',
      location: '/settings',
      child: SettingsScreen(useScaffold: false),
    ),
  ];
  for (final page in pages) {
    testWidgets('viewport matrix ${page.name}', (tester) async {
      RustLib.initMock(api: _ReviewApi());
      addTearDown(RustLib.dispose);
      for (final variant in variants) {
        for (final light in [false, true]) {
          await _capture(
            tester,
            size: variant.size,
            platform: variant.platform,
            devicePixelRatio: variant.ratio,
            filename:
                'viewport-${page.name}-${variant.name}-${light ? 'light' : 'dark'}.png',
            widget: _walletApp(
              ProviderScope(
                overrides: [
                  debugLoggingProvider.overrideWith(_ReviewDebugLogging.new),
                  transactionsProvider.overrideWith(
                    (ref) async => _viewportTransactions,
                  ),
                  activityHistoryProvider.overrideWith(
                    _ViewportActivityHistory.new,
                  ),
                ],
                child: AppShell(location: page.location, child: page.child),
              ),
              light: light,
              textScale: variant.scale,
              includeAppVersion: true,
            ),
            verify: (tester) {
              final shell = tester.getRect(find.byType(AppShell));
              expect(shell.left, greaterThanOrEqualTo(0));
              expect(shell.right, lessThanOrEqualTo(variant.size.width));
              expect(shell.top, greaterThanOrEqualTo(0));
              expect(shell.bottom, lessThanOrEqualTo(variant.size.height));
              final desktop =
                  variant.platform != TargetPlatform.android &&
                  variant.platform != TargetPlatform.iOS &&
                  variant.size.shortestSide >= 600;
              expect(
                find.byKey(const ValueKey('desktop-navigation-rail')),
                desktop ? findsOneWidget : findsNothing,
              );
              expect(
                find.byKey(const Key('mobile-navigation-bar')),
                desktop ? findsNothing : findsOneWidget,
              );
            },
          );
        }
      }
    });
  }
}

Future<NodeTestResult> _guideNodeTester({
  required String url,
  String? tlsPin,
}) async => NodeTestResult(
  success: true,
  latestBlockHeight: 4111871,
  transportMode: 'tor',
  tlsEnabled: true,
  tlsPinMatched: true,
  responseTimeMs: 86,
  serverVersion: 'lightwalletd',
  chainName: 'main',
);

// Read-only fixtures for visual review. No real wallet, secrets or network.
class _ReviewApi extends RestoredWalletApi {
  @override
  Future<SpendabilityStatus> crateApiGetSpendabilityStatus({
    required String walletId,
  }) async => SpendabilityStatus(
    spendable: true,
    rescanRequired: false,
    targetHeight: BigInt.from(4111871),
    anchorHeight: BigInt.from(4111871),
    validatedAnchorHeight: BigInt.from(4111871),
    repairQueued: false,
    reasonCode: '',
  );
  @override
  Future<PendingTx> crateApiBuildTx({
    required String walletId,
    required List<Output> outputs,
    BigInt? feeOpt,
  }) async {
    final total = outputs.fold(
      BigInt.zero,
      (sum, output) => sum + output.amount,
    );
    final fee = feeOpt ?? BigInt.from(10000);
    return PendingTx(
      id: 'visual-review-only',
      outputs: outputs,
      totalAmount: total,
      fee: fee,
      change: BigInt.zero,
      inputTotal: total + fee,
      numInputs: 2,
      expiryHeight: 4111891,
      createdAt: 1788134400,
    );
  }

  @override
  Future<bool> crateApiHasDuressPassphrase() async => false;

  @override
  Future<bool> crateApiHasAppPassphrase() async => true;

  @override
  Future<List<native.AddressBookEntryFfi>> crateApiListAddressBook({
    required String walletId,
  }) async => [
    native.AddressBookEntryFfi(
      id: 1,
      walletId: walletId,
      address: 'zs1samplecontactaddressnotforpayments',
      label: 'Alex',
      notes: 'Monthly studio rent',
      colorTag: native.AddressBookColorTag.blue,
      isFavorite: true,
      createdAt: 1788220800,
      updatedAt: 1788220800,
      useCount: 3,
    ),
  ];
}

class _ReviewSwap extends SwapViewModel {
  @override
  SwapViewModelState build() => SwapViewModelState(
    payAmountText: '0.25',
    fundingLtcBalance: Decimal.parse('1.5'),
    fundingArrrBalance: Decimal.parse('250'),
  );

  @override
  Future<void> refreshFundingBalances({bool clearMessages = true}) async {}

  @override
  Future<void> refreshOrderbook() async {}
}

class _ReviewContacts extends AddressBookNotifier {
  _ReviewContacts(this.contact);
  final AddressEntry contact;
  @override
  AddressBookState build() => AddressBookState(entries: [contact]);
}

class _ReviewDebugLogging extends DebugLoggingPreferenceNotifier {
  @override
  bool build() => true;
}

Future<void> _openReviewOverlay(WidgetTester tester, String page) async {
  if (page == 'send-contact-picker') {
    await tester.tap(findMaterialTooltip('Address Book'));
    await tester.pumpAndSettle();
    expect(find.text('Alex'), findsOneWidget);
  } else if (page == 'contact-add') {
    await tester.tap(find.text('Add Address'));
  } else if (page == 'debug-logging') {
    await tester.scrollUntilVisible(
      find.text('Debug logging'),
      400,
      scrollable: find
          .descendant(
            of: find.byType(SettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Debug logging'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Debug logging'));
    await tester.pumpAndSettle();
    expect(
      find.text('Share a redacted copy or clear the current log.'),
      findsOneWidget,
    );
  }
}

void _registerReviewCaptures() {
  final contact = AddressEntry(
    id: 1,
    walletId: 'guide-wallet',
    address: 'zs1samplecontactaddressnotforpayments',
    label: 'Alex',
    notes: 'Monthly studio rent',
    createdAt: DateTime(2026, 8, 30),
    updatedAt: DateTime(2026, 8, 30),
    colorTag: ColorTag.blue,
  );
  final pages = <String, Widget Function()>{
    'home': () => const AppShell(
      location: '/home',
      child: HomeScreen(useScaffold: false),
    ),
    'wallets-page': () =>
        const AppShell(location: '/pay', child: PayScreen(useScaffold: false)),
    'diagnostics': () => const DiagnosticsScreen(),
    'verify-build': () => VerifyBuildScreen(
      buildInfoLoader: () async => const {
        'version': '1.2.6',
        'gitCommit': '0123456789abcdef0123456789abcdef01234567',
        'buildDate': '2026-10-16T12:00:00Z',
        'rustVersion': '1.90.0',
        'targetTriple': 'x86_64-pc-windows-msvc',
      },
      releaseVerifier: (_, _) async => const ReleaseVerificationResult(
        status: ReleaseVerificationStatus.unavailable,
        reason: ReleaseVerificationReason.downloadFailed,
        releaseTag: 'v1.2.6',
        releaseUrl: 'https://github.com/PirateNetwork/Pirate-Unified-Light-Wallet/releases/tag/v1.2.6',
        signatureAssetName: 'signatures-v1.2.6.zip',
      ),
    ),
    'transaction': () => TransactionDetailScreen(
      txid: _guideTransactions.first.txid,
      transaction: _guideTransactions.first,
    ),
    'send': () => const SendScreen(),
    'send-contact-picker': () => const SendScreen(),
    'receive': () => const ReceiveScreen(),
    'activity': () => const AppShell(
      location: '/activity',
      child: ActivityScreen(useScaffold: false),
    ),
    'contact-picker': () => const AddressBookScreen(),
    'contact-add': () => const AddressBookScreen(),
    'debug-logging': () => const AppShell(
      location: '/settings',
      child: SettingsScreen(useScaffold: false),
    ),
    'contact-detail': () => AddressBookDetailScreen(entry: contact),
    'contact-edit': () =>
        AddressBookEditScreen(walletId: 'guide-wallet', entry: contact),
    'keys': () => const KeyManagementScreen(),
    'key-detail': () => const KeyDetailScreen(keyId: 1),
    'consolidate': () => const ConsolidateKeyScreen(keyId: 1),
    'sweep': () => const SweepKeyScreen(keyId: 1),
    'private-key': () => const ImportSpendingKeyScreen(),
    'viewing-key': () => const ViewingKeysImportScreen(),
    'watch-only': () => const WatchOnlyScreen(),
    'settings': () => const AppShell(
      location: '/settings',
      child: SettingsScreen(useScaffold: false),
    ),
    'network': () => const PrivacyShieldScreen(),
    'external-connections': () => const OutboundApiScreen(),
    'node': () => const NodeSettingsScreen(),
    'recovery-height': () => BirthdayHeightScreen(nodeTester: _guideNodeTester),
    'unlock': () => const UnlockScreen(),
    'duress': () => const PanicPinScreen(),
    'backup': () => const ExportSeedScreen(
      walletId: 'guide-wallet',
      walletName: 'My ARRR Wallet',
    ),
    'biometrics': () => const BiometricsScreen(),
    'passphrase': () => const PassphraseChangeScreen(),
    'setup-passphrase': () => const PassphraseSetupScreen(),
    'setup-biometrics': () => const OnboardingBiometricsScreen(),
    'setup-choices': () => const CreateOrImportScreen(),
    'restore-phrase': () => const SeedImportScreen(),
    'backup-warning': () => const BackupWarningScreen(),
    'theme': () => const ThemeScreen(),
    'currency': () => const CurrencyScreen(),
    'language': () => const LanguageScreen(),
    'phrase-language': () => const SeedPhraseLanguageScreen(),
    'swap-preferences': () => const SwapInterfaceScreen(),
    'terms': () => const TermsScreen(),
    'licenses': () => const LicensesScreen(),
    'payment-proof': () => const PaymentDisclosureVerifierScreen(),
    'swap': () => const SwapScreen(),
    'showcase': () => const ShowcaseHomeScreen(),
  };
  for (final page in pages.entries) {
    testWidgets('responsive review ${page.key}', (tester) async {
      RustLib.initMock(api: _ReviewApi());
      addTearDown(RustLib.dispose);
      await _capture(
        tester,
        size: const Size(320, 844),
        filename: 'responsive-${page.key}-phone.png',
        captureOverlay:
            page.key == 'contact-add' ||
            page.key == 'debug-logging' ||
            page.key == 'send-contact-picker',
        interact:
            page.key == 'contact-add' ||
                page.key == 'debug-logging' ||
                page.key == 'send-contact-picker'
            ? (tester) => _openReviewOverlay(tester, page.key)
            : null,
        widget: _walletApp(
          ProviderScope(
            overrides: [
              debugLoggingProvider.overrideWith(_ReviewDebugLogging.new),
              addressBookProvider('guide-wallet')
                  .overrideWith(() => _ReviewContacts(contact)),
              swapViewModelProvider.overrideWith(_ReviewSwap.new),
              syncLogsProvider.overrideWith((ref) async => []),
              lastCheckpointProvider.overrideWith((ref) async => null),
              arrrUsdPriceQuoteProvider.overrideWith(
                (ref) => const Stream.empty(),
              ),
              ltcUsdPriceQuoteProvider.overrideWith(
                (ref) => const Stream.empty(),
              ),
            ],
            child: page.value(),
          ),
          textScale: 1.6,
          includeReceiveState: true,
          includeAppVersion: true,
        ),
      );
    });
    testWidgets('review capture ${page.key}', (tester) async {
      RustLib.initMock(api: _ReviewApi());
      addTearDown(RustLib.dispose);
      for (final light in [false, true]) {
        for (final desktop in [false, true]) {
          await _capture(
            tester,
            size: desktop ? const Size(1280, 900) : const Size(390, 844),
            filename:
                'review-${page.key}-${desktop ? 'desktop' : 'phone'}-${light ? 'light' : 'dark'}.png',
            allowKnownBaselineOverflow:
                page.key == 'contacts' &&
                Platform.environment['PIRATE_REVIEW_BASELINE'] == 'true',
            platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
            captureOverlay:
                page.key == 'contact-add' ||
                page.key == 'debug-logging' ||
                page.key == 'send-contact-picker',
            interact:
                page.key == 'contact-add' ||
                    page.key == 'debug-logging' ||
                    page.key == 'send-contact-picker'
                ? (tester) => _openReviewOverlay(tester, page.key)
                : null,
            widget: _walletApp(
              ProviderScope(
                overrides: [
                  debugLoggingProvider.overrideWith(_ReviewDebugLogging.new),
                  addressBookProvider('guide-wallet')
                      .overrideWith(() => _ReviewContacts(contact)),
                  swapViewModelProvider.overrideWith(_ReviewSwap.new),
                  syncLogsProvider.overrideWith((ref) async => []),
                  lastCheckpointProvider.overrideWith((ref) async => null),
                  arrrUsdPriceQuoteProvider.overrideWith(
                    (ref) => const Stream.empty(),
                  ),
                  ltcUsdPriceQuoteProvider.overrideWith(
                    (ref) => const Stream.empty(),
                  ),
                ],
                child: page.value(),
              ),
              light: light,
              includeReceiveState: true,
              includeAppVersion: true,
            ),
          );
        }
      }
    });
  }
}

void _registerUtilityCaptures() {
  for (final page in [
    'scanner-error',
    'update-dialog',
    'privacy-dialog',
    'wallet-management',
    'sync-details',
  ]) {
    testWidgets('utility capture $page', (tester) async {
      RustLib.initMock(api: _ReviewApi());
      addTearDown(RustLib.dispose);
      for (final variant in [
        (size: const Size(390, 844), desktop: false, light: false, scale: 1.0),
        (size: const Size(390, 844), desktop: false, light: true, scale: 1.0),
        (size: const Size(1280, 900), desktop: true, light: false, scale: 1.0),
        (size: const Size(1280, 900), desktop: true, light: true, scale: 1.0),
        (size: const Size(320, 844), desktop: false, light: false, scale: 1.6),
        (size: const Size(320, 844), desktop: false, light: false, scale: 2.0),
      ]) {
        final screen = switch (page) {
          'scanner-error' => QrScannerScreen(
            readerBuilder: (_, controllerCreated) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                controllerCreated(
                  null,
                  Exception('Fixture camera unavailable'),
                );
              });
              return const SizedBox.expand();
            },
          ),
          'update-dialog' => const Scaffold(
            body: Center(
              child: DesktopUpdateDialog(
                currentVersion: 'v1.2.6',
                newVersion: 'v1.2.7',
              ),
            ),
          ),
          'privacy-dialog' => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showPrivacyPolicyDialog(context),
                child: const Text('Open privacy policy'),
              ),
            ),
          ),
          'wallet-management' => const AppShell(
            location: '/pay',
            child: PayScreen(useScaffold: false),
          ),
          _ => const AppShell(
            location: '/home',
            child: HomeScreen(useScaffold: false),
          ),
        };
        await _capture(
          tester,
          size: variant.size,
          filename:
              'utility-$page-${variant.desktop ? 'desktop' : 'phone'}-${variant.light ? 'light' : 'dark'}${variant.scale > 1.6
                  ? '-extra-large-text'
                  : variant.scale > 1
                  ? '-large-text'
                  : ''}.png',
          platform: variant.desktop
              ? TargetPlatform.windows
              : TargetPlatform.android,
          captureOverlay: page == 'privacy-dialog' || page == 'sync-details',
          widget: _walletApp(
            screen,
            light: variant.light,
            textScale: variant.scale,
            includeAppVersion: true,
          ),
          interact: (tester) async {
            if (page == 'privacy-dialog') {
              await tester.tap(find.text('Open privacy policy'));
            } else if (page == 'wallet-management') {
              await tester.ensureVisible(find.text('Accounts & addresses'));
              await tester.tap(find.text('Accounts & addresses'));
            } else if (page == 'sync-details') {
              final status = find.byKey(WalletSyncStatusAction.actionKey);
              await tester.ensureVisible(status);
              await tester.tap(status);
            }
            await tester.pumpAndSettle();
          },
        );
      }
    });
  }
}

class _GatewayReviewApi extends _ReviewApi {
  @override
  Future<TunnelMode> crateApiGetTunnel() async => const TunnelMode.tor();
  @override
  Future<native.NodeTestResult> crateApiTestNode({
    required String url,
    String? tlsPin,
  }) async => native.NodeTestResult(
    success: false,
    transportMode: 'tor',
    tlsEnabled: true,
    responseTimeMs: BigInt.from(120),
    errorMessage: 'HTTP status 502 Bad Gateway: <html><head><title>502 Bad Gateway</title></head><body><h1>502 Bad Gateway</h1><hr><center>nginx</center></body></html>',
  );
}

void _registerQualityCaptures() {
  for (final page in [
    'request-expanded',
    'transaction-expanded',
    'wallets',
    'connection-failure',
    'old-address',
  ]) {
    testWidgets('quality capture $page', (tester) async {
      RustLib.initMock(api: _GatewayReviewApi());
      addTearDown(RustLib.dispose);
      for (final desktop in [false, true]) {
        for (final light in [false, true]) {
          final baseline =
              Platform.environment['PIRATE_REVIEW_BASELINE'] == 'true';
          if (baseline && page == 'old-address') continue;
          final Widget screen = switch (page) {
            'transaction-expanded' => TransactionDetailScreen(
              txid: _guideTransactions.first.txid,
              transaction: _guideTransactions.first,
            ),
            'wallets' => ProviderScope(
              overrides: [
                walletsProvider.overrideWith(
                  (ref) async => [
                    for (var i = 0; i < 12; i++)
                      WalletMeta(
                        id: 'wallet-$i',
                        name: i == 0 ? 'Daily payments' : 'Savings wallet $i',
                        createdAt: 1787961600,
                        watchOnly: i == 2,
                        birthdayHeight: 3500000,
                        networkType: 'mainnet',
                      ),
                  ],
                ),
              ],
              child: const Scaffold(
                body: Center(child: WalletSwitcherButton()),
              ),
            ),
            'connection-failure' => const PrivacyShieldScreen(),
            _ => const ReceiveScreen(),
          };
          await _capture(
            tester,
            size: desktop ? const Size(1280, 900) : const Size(390, 844),
            platform: desktop ? TargetPlatform.windows : TargetPlatform.android,
            filename:
                'quality-$page-${desktop ? 'desktop' : 'phone'}-${light ? 'light' : 'dark'}.png',
            captureOverlay: [
              'wallets',
              'connection-failure',
              'old-address',
            ].contains(page),
            widget: _walletApp(
              screen,
              light: light,
              includeReceiveState: true,
              wallets: page == 'wallets'
                  ? [
                      for (var i = 0; i < 12; i++)
                        WalletMeta(
                          id: 'wallet-$i',
                          name: i == 0 ? 'Daily payments' : 'Savings wallet $i',
                          createdAt: 1787961600,
                          watchOnly: i == 2,
                          birthdayHeight: 3500000,
                          networkType: 'mainnet',
                        ),
                    ]
                  : null,
            ),
            interact: (tester) async {
              if (page == 'wallets') {
                await tester.tap(find.byType(WalletSwitcherButton));
                await tester.pumpAndSettle();
                expect(find.text('Savings wallet 3'), findsOneWidget);
              } else if (page == 'connection-failure') {
                await tester.ensureVisible(find.text('Test Node Connection'));
                await tester.pumpAndSettle();
                await tester.tap(find.text('Test Node Connection'));
                await tester.pumpAndSettle();
                expect(find.text('Connection Failed'), findsOneWidget);
                expect(find.textContaining('UnimplementedError'), findsNothing);
              } else if (page == 'old-address') {
                await tester.scrollUntilVisible(
                  find.text('Savings'),
                  350,
                  scrollable: find
                      .descendant(
                        of: find.byType(CustomScrollView),
                        matching: find.byType(Scrollable),
                      )
                      .first,
                );
                await tester.pumpAndSettle();
                await tester.tap(find.text('Savings'));
                await tester.pumpAndSettle();
                expect(
                  find.text(
                    'You can still receive payments here. Your current receive address stays the same.',
                  ),
                  findsOneWidget,
                );
              } else {
                final label = page == 'request-expanded'
                    ? 'Payment request (optional)'
                    : 'Technical details';
                await tester.ensureVisible(find.text(label));
                await tester.pumpAndSettle();
                for (var i = 0; i < 3; i++) {
                  await tester.tap(find.text(label));
                  await tester.pumpAndSettle();
                  final error = tester.takeException();
                  if (!baseline) expect(error, isNull);
                }
                await tester.ensureVisible(find.text(label));
                await tester.pumpAndSettle();
              }
            },
          );
        }
      }
    });
  }
}

// These fixtures stop at unsigned review. Any accidental signing or broadcast
// invocation is counted and fails the test; the mock never reaches a wallet.
class _PaymentVisualApi extends _ReviewApi {
  int builds = 0;
  int signatures = 0;
  int broadcasts = 0;
  bool rejectDisclosure = false;

  PendingTx _advancedPreview(String target) => PendingTx(
    id: 'visual-advanced-preview',
    outputs: [Output(addr: target, amount: BigInt.from(123456789), memo: null)],
    totalAmount: BigInt.from(123456789),
    fee: BigInt.from(10000),
    change: BigInt.zero,
    inputTotal: BigInt.from(123466789),
    numInputs: 2,
    expiryHeight: 4111891,
    createdAt: 1788134400,
  );

  @override
  Future<PendingTx> crateApiBuildSweepTx({
    required String walletId,
    required String targetAddress,
    BigInt? feeOpt,
    frb.Int64List? keyIdsFilter,
    frb.Int64List? addressIdsFilter,
  }) async => _advancedPreview(targetAddress);

  @override
  Future<PendingTx> crateApiBuildConsolidationTx({
    required String walletId,
    required int keyId,
    required String targetAddress,
    BigInt? feeOpt,
  }) async => _advancedPreview(targetAddress);

  @override
  Future<SignedTx> crateApiSignTxForKey({
    required String walletId,
    required PendingTx pending,
    required int keyId,
  }) async {
    signatures++;
    throw StateError('Visual review must never sign');
  }

  @override
  Future<PendingTx> crateApiBuildTx({
    required String walletId,
    required List<Output> outputs,
    BigInt? feeOpt,
  }) {
    builds++;
    return super.crateApiBuildTx(
      walletId: walletId,
      outputs: outputs,
      feeOpt: feeOpt,
    );
  }

  @override
  Future<SignedTx> crateApiSignTx({
    required String walletId,
    required PendingTx pending,
  }) async {
    signatures++;
    throw StateError('Visual review must never sign');
  }

  @override
  Future<SignedTx> crateApiSignTxFiltered({
    required String walletId,
    required PendingTx pending,
    frb.Int64List? keyIdsFilter,
    frb.Int64List? addressIdsFilter,
  }) async {
    signatures++;
    throw StateError('Visual review must never sign');
  }

  @override
  Future<String> crateApiBroadcastTx({required SignedTx signed}) async {
    broadcasts++;
    throw StateError('Visual review must never broadcast');
  }

  @override
  Future<PaymentDisclosureVerification> crateApiVerifyPaymentDisclosure({
    required String walletId,
    required String disclosure,
  }) async {
    if (rejectDisclosure) throw StateError('Invalid payment disclosure');
    return PaymentDisclosureVerification(
      disclosureType: 'sapling',
      txid: 'e89060e026faec5713f9fbdcb80647fc9c13815ebcdafff052d8c225545bddff',
      outputIndex: 0,
      address: _paymentVisualAddress,
      amount: BigInt.from(123456789),
      memo: _paymentVisualMemo,
      memoHex: '',
    );
  }
}

const _paymentVisualAddress =
    'zs1stashi9x4y0ku3z7g5m2r8e6p0q4w7t9n3c5v8b2x6a0s4d7f9h3j5k8l2p6q0w4e7r9t';
const _paymentVisualMemo =
    'Invoice 1042. Thank you for your work on the studio project. '
    'This complete private note must remain readable before approval, '
    'including this final sentence.';

Finder _paymentVisualField(String label, {int index = 0}) => find.descendant(
  of: find
      .byWidgetPredicate(
        (widget) =>
            widget is PInput && (widget.label == label || widget.hint == label),
      )
      .at(index),
  matching: find.byType(TextField),
);

Finder _paymentRecipientField(String label, int recipient) => find.descendant(
  of: find
      .ancestor(
        of: find.text('Recipient $recipient'),
        matching: find.byType(Column),
      )
      .first,
  matching: find.descendant(
    of: find.byWidgetPredicate(
      (widget) =>
          widget is PInput && (widget.label == label || widget.hint == label),
    ),
    matching: find.byType(TextField),
  ),
);

Future<void> _fillPaymentVisual(WidgetTester tester) async {
  await tester.enterText(
    _paymentVisualField('Paste address'),
    _paymentVisualAddress,
  );
  await tester.enterText(_paymentVisualField('Amount (ARRR)'), '1.23456789');
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.ensureVisible(find.text('Memo (optional)').first);
  await tester.tap(find.text('Memo (optional)').first);
  await tester.pumpAndSettle();
  await tester.ensureVisible(_paymentVisualField('Add a private note'));
  await tester.enterText(
    _paymentVisualField('Add a private note'),
    _paymentVisualMemo,
  );
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

void _registerPaymentQualityCaptures() {
  const stages = [
    'compose-memo',
    'multi-recipient',
    'source-selector',
    'review',
    'proof-result',
    'proof-error',
    'contact-qr',
  ];
  for (final stage in stages) {
    testWidgets('payment quality $stage', (tester) async {
      final api = _PaymentVisualApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      for (final variant in [
        (desktop: false, light: false, scale: 1.0),
        (desktop: false, light: true, scale: 1.0),
        (desktop: true, light: false, scale: 1.0),
        (desktop: true, light: true, scale: 1.0),
        (desktop: false, light: false, scale: 1.6),
      ]) {
        api.builds = 0;
        api.rejectDisclosure = stage == 'proof-error';
        final Widget screen;
        if (stage.startsWith('proof-')) {
          screen = const PaymentDisclosureVerifierScreen();
        } else if (stage == 'contact-qr') {
          screen = AddressBookDetailScreen(
            entry: AddressEntry(
              id: 1,
              walletId: 'guide-wallet',
              address: _paymentVisualAddress,
              label: 'Alex',
              notes: 'Monthly studio rent',
              createdAt: DateTime(2026, 8, 30),
              updatedAt: DateTime(2026, 8, 30),
              colorTag: ColorTag.blue,
            ),
          );
        } else {
          screen = const SendScreen();
        }
        await _capture(
          tester,
          size: variant.desktop
              ? const Size(1280, 900)
              : Size(variant.scale > 1 ? 320 : 390, 844),
          filename:
              'payment-$stage-${variant.desktop ? 'desktop' : 'phone'}-${variant.light ? 'light' : 'dark'}${variant.scale > 1 ? '-160' : ''}.png',
          platform: variant.desktop
              ? TargetPlatform.windows
              : TargetPlatform.android,
          captureOverlay: stage == 'source-selector',
          widget: _walletApp(
            screen,
            unlocked: true,
            light: variant.light,
            textScale: variant.scale,
          ),
          interact: (tester) async {
            if (stage == 'contact-qr') {
              await tester.ensureVisible(find.text('Show QR'));
              await tester.tap(find.text('Show QR'));
              await tester.pumpAndSettle();
              await tester.ensureVisible(
                find.byKey(const Key('contact-address-qr')),
              );
              expect(find.text('Hide QR'), findsOneWidget);
            } else if (stage.startsWith('proof-')) {
              await tester.enterText(
                _paymentVisualField('Paste a payment proof'),
                'pirate-sapling-payment-disclosure1qreviewfixture',
              );
              FocusManager.instance.primaryFocus?.unfocus();
              await tester.pumpAndSettle();
              await tester.ensureVisible(find.text('Verify proof'));
              await tester.pumpAndSettle();
              expect(find.text('Verify proof').hitTestable(), findsOneWidget);
              await tester.tap(find.text('Verify proof'));
              await tester.pumpAndSettle();
              final title = stage == 'proof-error'
                  ? 'Verification failed'
                  : 'Payment proof verified';
              await tester.ensureVisible(find.text(title));
              await tester.pumpAndSettle();
              expect(find.text(title), findsOneWidget);
              if (stage == 'proof-result') {
                expect(find.text('1.23456789 ARRR'), findsOneWidget);
                expect(find.text(_paymentVisualMemo), findsOneWidget);
                final amount = tester.widget<SelectableText>(
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is SelectableText &&
                        widget.data == '1.23456789 ARRR',
                  ),
                );
                expect(amount.maxLines, 1);
                if (variant.scale > 1) {
                  final paragraph = tester.renderObject<RenderParagraph>(
                    find.text(title),
                  );
                  final word = paragraph.getBoxesForSelection(
                    TextSelection(
                      baseOffset: 0,
                      extentOffset: title.indexOf(' '),
                    ),
                  );
                  expect(word.map((box) => box.top).toSet(), hasLength(1));
                }
              }
            } else if (stage == 'source-selector') {
              await tester.ensureVisible(find.text('Additional options'));
              await tester.tap(find.text('Additional options'));
              await tester.pumpAndSettle();
              await tester.ensureVisible(find.text('Spend from'));
              await tester.tap(find.text('Spend from'));
              await tester.pumpAndSettle();
              expect(
                find.text('Let the wallet choose notes automatically.'),
                findsOneWidget,
              );
              await tester.scrollUntilVisible(
                find.text('Show change (advanced)'),
                200,
                scrollable: find
                    .byWidgetPredicate(
                      (widget) =>
                          widget is Scrollable &&
                          widget.axisDirection == AxisDirection.down,
                    )
                    .last,
              );
              expect(find.text('Show change (advanced)'), findsOneWidget);
            } else {
              await _fillPaymentVisual(tester);
              if (stage == 'compose-memo') {
                await tester.ensureVisible(find.text('Additional options'));
                await tester.tap(find.text('Additional options'));
                await tester.pumpAndSettle();
                expect(find.text('Spend from'), findsOneWidget);
                expect(find.text('Network fee'), findsWidgets);
              } else if (stage == 'multi-recipient') {
                await tester.ensureVisible(find.text('Add recipient'));
                await tester.tap(find.text('Add recipient'));
                await tester.pumpAndSettle();
                await tester.scrollUntilVisible(
                  find.text('Recipient 2'),
                  200,
                  scrollable: find
                      .byWidgetPredicate(
                        (widget) =>
                            widget is Scrollable &&
                            widget.axisDirection == AxisDirection.down,
                      )
                      .first,
                );
                await tester.ensureVisible(
                  _paymentRecipientField('Paste address', 2),
                );
                await tester.enterText(
                  _paymentRecipientField('Paste address', 2),
                  _paymentVisualAddress,
                );
                await tester.enterText(
                  _paymentRecipientField('Amount (ARRR)', 2),
                  '2',
                );
                FocusManager.instance.primaryFocus?.unfocus();
                expect(find.text('Recipient 2'), findsOneWidget);
                expect(findMaterialTooltip('Remove'), findsWidgets);
              } else {
                await tester.ensureVisible(find.text('Review transaction'));
                await tester.tap(find.text('Review transaction'));
                await tester.pumpAndSettle();
                expect(find.text('Review'), findsOneWidget);
                expect(find.text(_paymentVisualMemo), findsOneWidget);
                expect(api.builds, 1);
                expect(find.text('Unlock to send'), findsOneWidget);
                if (!variant.desktop) {
                  await tester.ensureVisible(find.text('Unlock to send'));
                  await tester.pumpAndSettle();
                  final edit = tester.getRect(find.text('Edit'));
                  final confirm = tester.getRect(find.text('Unlock to send'));
                  expect(edit.bottom, lessThan(confirm.top));
                  final label = tester.renderObject<RenderParagraph>(
                    find.text('Edit'),
                  );
                  final boxes = label.getBoxesForSelection(
                    const TextSelection(baseOffset: 0, extentOffset: 4),
                  );
                  expect(boxes.map((box) => box.top).toSet(), hasLength(1));
                }
                // Do not activate the confirmation button.
              }
            }
            expect(api.signatures, 0);
            expect(api.broadcasts, 0);
          },
        );
      }
    });
  }
}

// Additional finishing-pass renders exercise Apple layouts, scaled desktop
// surfaces and increased contrast. Native permissions/hardware remain outside
// this mocked, read-only visual harness.
void _registerFinishingCaptures() {
  const variants = [
    (
      name: 'android',
      platform: TargetPlatform.android,
      size: Size(390, 844),
      scale: 1.0,
      ratio: 1.0,
      contrast: false,
    ),
    (
      name: 'ios',
      platform: TargetPlatform.iOS,
      size: Size(390, 844),
      scale: 1.0,
      ratio: 1.0,
      contrast: false,
    ),
    (
      name: 'macos',
      platform: TargetPlatform.macOS,
      size: Size(1280, 900),
      scale: 1.0,
      ratio: 1.0,
      contrast: false,
    ),
    (
      name: 'windows',
      platform: TargetPlatform.windows,
      size: Size(1280, 900),
      scale: 1.0,
      ratio: 1.0,
      contrast: false,
    ),
    (
      name: 'linux',
      platform: TargetPlatform.linux,
      size: Size(1024, 768),
      scale: 1.0,
      ratio: 1.0,
      contrast: false,
    ),
    (
      name: 'narrow-160',
      platform: TargetPlatform.android,
      size: Size(320, 844),
      scale: 1.6,
      ratio: 1.0,
      contrast: false,
    ),
    (
      name: 'windows-150',
      platform: TargetPlatform.windows,
      size: Size(1024, 768),
      scale: 1.0,
      ratio: 1.5,
      contrast: false,
    ),
    (
      name: 'high-contrast',
      platform: TargetPlatform.android,
      size: Size(390, 844),
      scale: 1.0,
      ratio: 1.0,
      contrast: true,
    ),
  ];
  for (final page in [
    'recovery',
    'recovery-exact',
    'recovery-date',
    'passphrase-ready',
    'proof-explained',
    'review',
    'review-details',
    'sweep-preview',
    'consolidation-preview',
    'receive-operation-error',
  ]) {
    testWidgets('finishing capture $page', (tester) async {
      final api = _PaymentVisualApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      for (final variant in variants) {
        for (final light in [false, true]) {
          final Widget screen = switch (page) {
            'recovery' || 'recovery-exact' || 'recovery-date' => ProviderScope(
              overrides: [
                onboardingControllerProvider.overrideWith(
                  () => _GuideOnboardingController(
                    const OnboardingState(
                      mode: OnboardingMode.import,
                      mnemonic: _guideMnemonic,
                      mnemonicLanguage: MnemonicLanguage.english,
                      passphrase: 'local-only-test-passphrase',
                    ),
                  ),
                ),
              ],
              child: const BirthdayPickerScreen(),
            ),
            'passphrase-ready' => const PassphraseSetupScreen(),
            'proof-explained' => const PaymentDisclosureVerifierScreen(),
            'sweep-preview' => const SweepKeyScreen(keyId: 1),
            'consolidation-preview' => const ConsolidateKeyScreen(keyId: 1),
            'receive-operation-error' => const ReceiveScreen(),
            _ => const SendScreen(),
          };
          await _capture(
            tester,
            size: variant.size,
            platform: variant.platform,
            devicePixelRatio: variant.ratio,
            filename:
                'finish-$page-${variant.name}-${light ? 'light' : 'dark'}.png',
            widget: _walletApp(
              screen,
              light: light,
              highContrast: variant.contrast,
              textScale: variant.scale,
              unlocked: true,
              includeReceiveState: page == 'receive-operation-error',
              receiveError: page == 'receive-operation-error'
                  ? 'Could not create a new address. Your previous addresses still work. Please try again.'
                  : null,
            ),
            interact: (tester) async {
              if (page == 'recovery-exact' || page == 'recovery-date') {
                final choice = find.byKey(
                  Key(
                    page == 'recovery-exact'
                        ? 'birthday-exact-height'
                        : 'birthday-approximate-date',
                  ),
                );
                await tester.ensureVisible(choice);
                await tester.tap(choice);
                await tester.pumpAndSettle();
                if (page == 'recovery-exact') {
                  final input = find.descendant(
                    of: find.byKey(const Key('birthday-height-input')),
                    matching: find.byType(TextField),
                  );
                  await tester.ensureVisible(input);
                  await tester.enterText(input, '1');
                }
                FocusManager.instance.primaryFocus?.unfocus();
              } else if (page == 'passphrase-ready') {
                final inputs = find.byType(TextField);
                await tester.enterText(inputs.at(0), 'Local-fixture-927!');
                await tester.enterText(inputs.at(1), 'Local-fixture-927!');
                FocusManager.instance.primaryFocus?.unfocus();
              } else if (page == 'proof-explained') {
                await tester.scrollUntilVisible(
                  find.text('How this works'),
                  250,
                  scrollable: find
                      .byWidgetPredicate(
                        (widget) =>
                            widget is Scrollable &&
                            widget.axisDirection == AxisDirection.down,
                      )
                      .first,
                );
                await tester.pumpAndSettle();
                await tester.tap(find.text('How this works'));
                await tester.pumpAndSettle();
                expect(
                  tester
                      .widget<AnimatedRotation>(
                        find.byKey(const Key('proof-explanation-chevron')),
                      )
                      .turns,
                  0.5,
                );
              } else if (page == 'sweep-preview' ||
                  page == 'consolidation-preview') {
                if (page == 'sweep-preview') {
                  await tester.enterText(
                    _paymentVisualField('Target address'),
                    _paymentVisualAddress,
                  );
                  FocusManager.instance.primaryFocus?.unfocus();
                }
                final preview = find.text(
                  page == 'sweep-preview'
                      ? 'Preview sweep'
                      : 'Preview consolidation',
                );
                await tester.ensureVisible(preview);
                await tester.tap(preview);
                await tester.pumpAndSettle();
                expect(find.text('Preview'), findsOneWidget);
                expect(find.text('Total leaving wallet'), findsOneWidget);
              } else if (page.startsWith('review')) {
                await _fillPaymentVisual(tester);
                await tester.ensureVisible(find.text('Review transaction'));
                await tester.tap(find.text('Review transaction'));
                await tester.pumpAndSettle();
                expect(find.text(_paymentVisualMemo), findsOneWidget);
                expect(find.text('Unlock to send'), findsOneWidget);
                if (page == 'review-details') {
                  await tester.ensureVisible(find.text('Technical details'));
                  await tester.tap(find.text('Technical details'));
                  await tester.pumpAndSettle();
                  expect(find.text('Expiry block'), findsOneWidget);
                }
              }
              // Review the top of each page; _capture also walks its full
              // scroll extent. Never confuse a scrolled still with clipping.
              for (final scroll in tester.stateList<ScrollableState>(
                find.byType(Scrollable),
              )) {
                if (scroll.position.hasContentDimensions &&
                    scroll.position.maxScrollExtent > 0 &&
                    scroll.axisDirection == AxisDirection.down) {
                  scroll.position.jumpTo(scroll.position.minScrollExtent);
                }
              }
              await tester.pumpAndSettle();
              expect(api.signatures, 0);
              expect(api.broadcasts, 0);
            },
          );
        }
      }
    });
  }
}
