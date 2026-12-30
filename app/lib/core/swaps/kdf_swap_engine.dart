import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:komodo_defi_sdk/komodo_defi_sdk.dart';
import 'package:komodo_defi_framework/komodo_defi_framework.dart'
    as kdf_framework;
import 'package:komodo_defi_rpc_methods/komodo_defi_rpc_methods.dart'
    show
        ActivationMode,
        ActivationRpcData,
        GeneralErrorResponse,
        ZhtlcActivationParams;
import 'package:komodo_defi_types/komodo_defi_types.dart' as kdf_types;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../ffi/ffi_bridge.dart';
import '../ffi/generated/api.dart' show installSwapSaplingParameters;
import '../ffi/generated/models.dart'
    show
        TunnelMode,
        TunnelMode_Direct,
        TunnelMode_I2p,
        TunnelMode_Socks5,
        TunnelMode_Tor;
import '../i18n/arb_text_localizer.dart';
import '../logging/debug_event_log.dart';
import '../logging/debug_log_controller.dart';
import '../logging/keychain_diagnostics.dart';
import '../network/transport_change_barrier.dart';
import '../security/app_secure_storage.dart';
import 'kdf_arrr_activation_progress.dart';
import 'kdf_local_read_rpc.dart';
import 'kdf_network.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_recovery.dart';
import 'kdf_reloaded_arrr_scan.dart';
import 'kdf_seed_nodes.dart';
import 'kdf_swap_payloads.dart';
import 'kdf_swap_servers.dart';
import 'kdf_trade_numbers.dart';
import 'swap_execution_status.dart';
import 'swap_keychain_access.dart';
import 'swap_models.dart';
import 'windows_legacy_swap_storage.dart';

export 'kdf_recovery.dart';
export 'swap_execution_status.dart';

class KdfSwapEngineException implements Exception {
  const KdfSwapEngineException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

typedef KdfSwapNetworkPolicyReader = KdfSwapNetworkPolicy Function();
typedef KdfSwapStartupForTesting = Future<void> Function(
  String walletId,
  KdfSwapNetworkPolicy policy,
  int generation,
);
typedef KdfSwapRpcForTesting = Future<Map<String, dynamic>> Function(
  Map<String, dynamic> request,
);

typedef KdfSwapStopForTesting = Future<kdf_framework.StopStatus> Function();

/// The pinned desktop SDK can catch a process cleanup failure and still return
/// the successful RPC result. Confirm the SDK's own process-exit event as well.
/// The SDK classifies child output before sending fixed startup diagnostics.
class _DesktopKdfProcessStatus {
  _DesktopKdfProcessStatus(this._clock);

  static final _exitEvent = RegExp(r'^KDF process exited with code: (-?\d+)$');
  static final _launchFailureEvent = RegExp(
    '^KDF desktop launch failed: '
    r'(helperLookup|helperNotFound|coinConfig|spawn|privateConfig)(?: (-?\d+))?$',
  );
  static final _diagnosticEvent = RegExp(
    '^KDF startup diagnostic: '
    '(preparingLaunch|processCreated|handoffComplete|handoffTimeout|handoffFailed|handoffExit|'
    'nativeStarted|configMissing|configInvalid|coinFileMissing|dynamicLibrary|'
    'dynamicSymbol|rpcBind|rpcReady|rpcTimeout|rpcTransport|rpcHttp|'
    r'rpcInvalidResponse)(?: (-?\d+))?$',
  );
  final Stopwatch? _clock;
  final launchTimesMs = <int>[];
  final exitTimesMs = <int>[];
  int _launched = 0;
  int _exited = 0;
  int? lastExitCode;
  String? launchFailure;
  int? launchOsError;

  void observe(String message) {
    if (message.startsWith('Launched executable: ')) {
      _launched++;
      launchFailure = null;
      launchOsError = null;
      if (_clock case final clock? when clock.isRunning) {
        launchTimesMs.add(clock.elapsedMilliseconds);
      }
    }
    if (_exitEvent.firstMatch(message) case final match?) {
      _exited++;
      lastExitCode = int.tryParse(match[1]!);
      if (_clock case final clock? when clock.isRunning) {
        exitTimesMs.add(clock.elapsedMilliseconds);
      }
    }
    if (_launchFailureEvent.firstMatch(message) case final match?) {
      launchFailure = match[1];
      launchOsError = int.tryParse(match[2] ?? '');
    }
    if (_clock case final clock? when clock.isRunning) {
      final match = _diagnosticEvent.firstMatch(message);
      if (match == null) return;
      unawaited(
        appendDebugEvent(
          id: 'log_kdf_startup_diagnostic',
          message: 'Swap engine startup diagnostic',
          fields: {
            'elapsed_ms': clock.elapsedMilliseconds,
            'diagnostic_code': match[1],
            'detail_code': ?int.tryParse(match[2] ?? ''),
          },
        ),
      );
    }
  }

  bool get allExited => _launched == _exited;
}

typedef KdfSwapAssetActivationForTesting =
    Stream<kdf_types.ActivationProgress> Function(String ticker);

/// SDK activation failures are emitted as progress values, not necessarily
/// thrown. Draining this stream without checking them can report a ready coin
/// after its activation has actually failed.
Future<void> ensureKdfAssetActivated(
  Stream<kdf_types.ActivationProgress> progress, {
  required String ticker,
  Duration? timeout,
}) => _awaitAssetActivation(StreamIterator(progress), ticker, timeout);

Future<void> _awaitAssetActivation(
  StreamIterator<kdf_types.ActivationProgress> updates,
  String ticker, [
  Duration? timeout,
]) async {
  final clock = timeout == null ? null : (Stopwatch()..start());
  var completed = false;
  try {
    while (true) {
      final next = updates.moveNext();
      final hasUpdate = await (clock == null
          ? next
          : next.timeout(timeout! - clock.elapsed));
      if (!hasUpdate) break;
      final step = updates.current;
      if (step.isError) {
        throw KdfSwapEngineException(
          '$ticker swap activation failed.',
          step.errorMessage,
        );
      }
      completed = completed || step.isSuccess;
    }
  } on KdfSwapEngineException {
    rethrow;
  } catch (error) {
    throw KdfSwapEngineException('$ticker swap activation failed.', error);
  } finally {
    await updates.cancel();
  }
  if (!completed) {
    throw KdfSwapEngineException(
      '$ticker swap activation ended before it was ready.',
    );
  }
}

enum _KdfSeedMatch { canonical, legacyLocalized, mismatch }

enum _KdfStartupPhase {
  stoppingPreviousSession,
  checkingNetwork,
  checkingRpcPort,
  loadingServers,
  loadingWalletIdentity,
  initializingSdk,
  authenticatingWallet,
  registeringWallet,
  verifyingWalletIdentity,
  verifyingRuntime,
}

class KdfSwapNetworkPolicy {
  const KdfSwapNetworkPolicy._({
    required this.name,
    required this.isSupported,
    this.blockedMessage,
  });

  const KdfSwapNetworkPolicy.direct()
    : this._(name: 'direct', isSupported: true);

  const KdfSwapNetworkPolicy._directWithTorWallet()
    : this._(name: 'wallet-tor', isSupported: true);

  const KdfSwapNetworkPolicy.socks5()
    : this._(
        name: 'socks5',
        isSupported: false,
        blockedMessage: 'Swaps are unavailable with SOCKS5 until the swap engine can enforce proxy routing. Your privacy setting has not changed.',
      );

  const KdfSwapNetworkPolicy.blocked(this.name, this.blockedMessage)
    : isSupported = false;

  factory KdfSwapNetworkPolicy.forWalletTransport(TunnelMode mode) =>
      switch (mode) {
        TunnelMode_Direct() => const KdfSwapNetworkPolicy.direct(),
        TunnelMode_Tor() => const KdfSwapNetworkPolicy._directWithTorWallet(),
        TunnelMode_I2p() => KdfSwapNetworkPolicy.blocked(
          'I2P',
          'Swaps are unavailable with I2P until the swap engine can enforce I2P routing. Your privacy setting has not changed.'
              .tr,
        ),
        TunnelMode_Socks5() => const KdfSwapNetworkPolicy.socks5(),
      };

  final String name;
  final bool isSupported;
  final String? blockedMessage;

  void assertSupported() {
    if (isSupported) return;
    throw KdfSwapEngineException(
      blockedMessage ??
          'Swaps are disabled because KDF cannot honor $name networking.',
    );
  }
}

bool isKdfInsufficientBalanceError(Object error, {String? coin}) {
  final normalizedCoin = coin?.toUpperCase();
  final candidate = error is KdfSwapEngineException ? error.cause : error;
  // Keep raw SDK/RPC errors available for classification without rendering
  // request credentials, signed transaction bytes or swap secrets in the UI.
  final text = candidate?.toString() ?? error.toString();

  if (_hasInsufficientBalance(candidate, normalizedCoin)) return true;
  if (!text.contains('NotSufficientBalance')) return false;
  return normalizedCoin == null || text.toUpperCase().contains(normalizedCoin);
}

bool _hasInsufficientBalance(Object? value, String? normalizedCoin) {
  if (value is Map) {
    final json = Map<String, dynamic>.from(value);
    if (json['error_type'] == 'NotSufficientBalance') {
      if (normalizedCoin == null) return true;
      final errorData = json['error_data'];
      if (errorData is Map) {
        return errorData['coin']?.toString().toUpperCase() == normalizedCoin;
      }
      return json.toString().toUpperCase().contains(normalizedCoin);
    }
    return json.values.any(
      (entry) => _hasInsufficientBalance(entry, normalizedCoin),
    );
  }
  if (value is Iterable) {
    return value.any((entry) => _hasInsufficientBalance(entry, normalizedCoin));
  }
  return false;
}

class KdfSwapEngine {
  static const _rpcPort = 7783;
  KdfSwapEngine({
    FlutterSecureStorage? storage,
    SwapKeychainAccess? keychainAccess,
    this._networkPolicyReader,
    this._startupForTesting,
    this._rpcForTesting,
    this._assetActivationForTesting,
    this._stopForTesting,
  }) : _storage = storage ?? appSecureStorage,
       _keychainAccess = keychainAccess ?? SwapKeychainAccess();

  static const supportedBase = 'ARRR';
  static const supportedRel = 'LTC';
  static const supportedVarrr = 'vARRR';
  static const _pinnedReloadedVersion = 'R0.6.1-beta.1-e60f1ed';
  static const _walletPasswordKeyPrefix = 'pirate_kdf_wallet_password_v1';
  static const _walletScanStartKeyPrefix = 'pirate_kdf_wallet_scan_start_v1';

  final FlutterSecureStorage _storage;
  final SwapKeychainAccess _keychainAccess;
  final KdfSwapNetworkPolicyReader? _networkPolicyReader;
  final KdfSwapStartupForTesting? _startupForTesting;
  final KdfSwapRpcForTesting? _rpcForTesting;
  final KdfSwapAssetActivationForTesting? _assetActivationForTesting;
  final KdfSwapStopForTesting? _stopForTesting;
  final _assetActivations = <String, Future<void>>{};
  final _arrrActivationProgress = ValueNotifier<KdfArrrActivationProgress?>(
    null,
  );
  final _activationUpdates = <StreamIterator<kdf_types.ActivationProgress>>{};
  final _subscribedOrderbooks = <SwapPair>{};
  Future<void>? _runtimeVerification;
  KomodoDefiSdk? _sdk;
  String? _walletId;
  String? _rpcPassword;
  KdfReloadedArrrScan? _arrrScan;
  KdfSwapServers? _swapServers;
  KdfSwapNetworkPolicy? _networkPolicy;
  Future<void>? _startup;
  String? _startupWalletId;
  KdfSwapNetworkPolicy? _startupNetworkPolicy;
  final _pendingStartups = <Future<void>>{};
  Future<void>? _sdkDisposal;
  Future<void>? _stopping;
  Future<void>? _shutdown;
  bool _closing = false;
  int _lifecycleGeneration = 0;
  String? _leasedWalletId;
  int _walletLeaseCount = 0;
  final _ownedFrameworks =
      <KomodoDefiSdk, Future<kdf_framework.StopStatus> Function()>{};
  bool _unverifiedShutdown = false;

  bool get isRunning => _sdk != null && _walletId != null;

  ValueListenable<KdfArrrActivationProgress?> get arrrActivationProgress =>
      _arrrActivationProgress;

  bool isRunningForWallet(String walletId) =>
      _sdk != null && _walletId == walletId;

  Future<void> ensureStarted(String walletId) async {
    if (_closing) {
      throw const KdfSwapEngineException('The swap engine is shutting down.');
    }
    // The pinned SDK filters its seed registry to this compiled default.
    // Refuse a future dependency change before it can launch another network.
    if (kdf_types.kDefaultNetId != kdfReloadedNetId) {
      throw const KdfSwapEngineException(
        'The swap SDK is configured for an unsupported network.',
      );
    }
    if (_leasedWalletId != null && _leasedWalletId != walletId) {
      throw const KdfSwapEngineException(
        'Another wallet has an active swap operation. Wait for it to pause before switching the swap engine.',
      );
    }
    final policy = _currentNetworkPolicy()..assertSupported();
    if (_sdk != null &&
        _walletId == walletId &&
        _sameNetworkPolicy(_networkPolicy, policy)) {
      return;
    }
    final existingStartup = _startup;
    if (existingStartup != null &&
        _startupWalletId == walletId &&
        _sameNetworkPolicy(_startupNetworkPolicy, policy)) {
      return existingStartup;
    }
    final generation = ++_lifecycleGeneration;
    final startup = _keychainAccess.run(walletId, () async {
      if (generation != _lifecycleGeneration) return;
      await (_startupForTesting?.call(walletId, policy, generation) ??
          withKdfSeedRegistry(() => _start(walletId, policy, generation)));
    });
    _pendingStartups.add(startup);
    _startup = startup;
    _startupWalletId = walletId;
    _startupNetworkPolicy = policy;
    try {
      await startup;
    } finally {
      _pendingStartups.remove(startup);
      if (identical(_startup, startup)) {
        _startup = null;
        _startupWalletId = null;
        _startupNetworkPolicy = null;
      }
    }
  }

  Future<void> activateArrrLtc() async {
    await activatePair(SwapPair.arrrLtc);
  }

  /// Reserve the single-wallet engine before the first await. A background
  /// warmup must never switch wallets underneath an operation involving funds.
  Future<T> withWallet<T>(String walletId, Future<T> Function() action) async {
    final release = await retainWallet(walletId);
    try {
      return await action();
    } finally {
      release();
    }
  }

  /// Keep the embedded engine alive for an open order or funded HTLC between
  /// polling calls. The owner releases this only after its durable operations
  /// have settled. App lock/privacy shutdown can still explicitly stop KDF.
  Future<void Function()> retainWallet(String walletId) async {
    if (_leasedWalletId != null && _leasedWalletId != walletId) {
      throw const KdfSwapEngineException(
        'The swap engine is busy with another wallet.',
      );
    }
    _leasedWalletId = walletId;
    _walletLeaseCount += 1;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      _walletLeaseCount -= 1;
      if (_walletLeaseCount == 0) _leasedWalletId = null;
    }

    try {
      await ensureStarted(walletId);
      return release;
    } catch (_) {
      release();
      rethrow;
    }
  }

  Future<void> activatePair(SwapPair pair) =>
      _activateAssets([pair.relTicker, pair.baseTicker]);

  Future<void> activateAsset(SwapAsset asset) =>
      _activateAssets([asset.ticker]);

  Future<void> _activateAssets(List<String> tickers) async {
    _currentNetworkPolicy().assertSupported();
    final sdk = _assetActivationForTesting == null ? _requireSdk() : null;
    final generation = _lifecycleGeneration;
    await _ensureSupportedRuntime();
    for (final ticker in tickers) {
      _assertActivationEpoch(sdk, generation);
      await _activateAsset(ticker, sdk, generation);
    }
  }

  Future<void> _ensureSupportedRuntime() async {
    final verification = _runtimeVerification ??= _verifySupportedRuntime(
      _rpc,
      _requireRpcPass(),
    );
    try {
      await verification;
    } catch (_) {
      if (identical(_runtimeVerification, verification)) {
        _runtimeVerification = null;
      }
      rethrow;
    }
  }

  Future<void> _verifySupportedRuntime(
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic>) request,
    String rpcPassword,
  ) async {
    final version = await request({
      'method': 'version',
      'userpass': rpcPassword,
    });
    if (version['result'] != _pinnedReloadedVersion) {
      throw const KdfSwapEngineException(
        'The bundled swap engine is incompatible. Install the current Stashi testing build with KDF Reloaded before adding swap funds.',
      );
    }
    // Version alone does not identify a process's network. This public RPC is
    // available before coin activation, including when the market is empty.
    final book = await request(
      KdfSwapPayloads.orderbook(
        rpcPass: rpcPassword,
        base: SwapPair.arrrLtc.baseTicker,
        rel: SwapPair.arrrLtc.relTicker,
      ),
    );
    _assertMarketNetwork(book, SwapPair.arrrLtc);
  }

  void _assertMarketNetwork(Map<String, dynamic> response, SwapPair pair) {
    final result = response['result'] is Map
        ? response['result'] as Map
        : response;
    // V2 names this net_id; the legacy response uses netid. Reject missing,
    // malformed or conflicting identities rather than guessing the network.
    final networks = [
      if (result.containsKey('net_id')) result['net_id'],
      if (result.containsKey('netid')) result['netid'],
    ];
    if (networks.isEmpty ||
        networks.any((id) => id is! int || id != kdfReloadedNetId)) {
      throw const KdfSwapEngineException(
        'The swap engine network could not be verified. Stashi only supports network 8762.',
      );
    }
    if (result['base'] != pair.baseTicker || result['rel'] != pair.relTicker) {
      throw const KdfSwapEngineException(
        'The swap engine returned a different market. Refresh before continuing.',
      );
    }
    if (result['asks'] is! List || result['bids'] is! List) {
      throw const KdfSwapEngineException(
        'The swap engine returned invalid market data. Try refreshing.',
      );
    }
  }

  Future<void> _activateAsset(
    String ticker,
    KomodoDefiSdk? sdk,
    int generation,
  ) async {
    // Warmup, balance polling and a quote may request the same coin together.
    // Share the result instead of starting duplicate native activation tasks.
    final existing = _assetActivations[ticker];
    if (existing != null) return existing;
    final activation = _runAssetActivation(ticker, sdk, generation);
    _assetActivations[ticker] = activation;
    var activated = false;
    try {
      await activation;
      activated = true;
    } finally {
      _assetActivations.removeWhere(
        (asset, pending) => asset == ticker && identical(pending, activation),
      );
      if (ticker == supportedBase && generation == _lifecycleGeneration) {
        _arrrActivationProgress.value = activated
            ? null
            : (phase: KdfArrrActivationPhase.failed, percent: null);
      }
    }
  }

  Future<void> _runAssetActivation(
    String ticker,
    KomodoDefiSdk? sdk,
    int generation,
  ) async {
    final tracker = ticker == supportedBase
        ? KdfArrrActivationProgressTracker(
            firstBlockHeight: _arrrScan?.firstBlockHeight,
          )
        : null;
    final activationClock =
        ticker == supportedBase && DebugLogController.isEnabled
        ? (Stopwatch()..start())
        : null;
    kdf_types.ActivationStep? lastStep;
    var failureCode = 'unknown';
    var activated = false;
    try {
      _assertActivationEpoch(sdk, generation);
      if (tracker != null) {
        _arrrActivationProgress.value = (
          phase: KdfArrrActivationPhase.preparing,
          percent: null,
        );
      }
      final progress =
          _assetActivationForTesting?.call(ticker) ??
          (ticker == supportedBase
              ? _activateArrr(sdk!, generation)
              : sdk!.assets.activateAsset(
                  _swapServers!.forActivation(_findAsset(sdk, ticker)),
                ));
      final updates = StreamIterator(
        progress.map((step) {
          _assertActivationEpoch(sdk, generation);
          if (tracker != null && !step.isError) {
            _arrrActivationProgress.value = tracker.update(step);
          }
          if (activationClock == null) return step;

          final details = step.progressDetails;
          final currentStep = details?.currentStep;
          if (step.isError) {
            failureCode = details?.errorCode ?? 'unknown';
          } else if (currentStep != null && currentStep != lastStep) {
            lastStep = currentStep;
            unawaited(
              appendDebugEvent(
                id: 'log_arrr_activation_phase',
                message: 'ARRR activation phase observed',
                fields: {
                  'phase': currentStep.name,
                  'elapsed_ms': activationClock.elapsedMilliseconds,
                },
              ),
            );
          }
          return step;
        }),
      );
      _activationUpdates.add(updates);
      try {
        await _awaitAssetActivation(updates, ticker);
      } finally {
        _activationUpdates.remove(updates);
      }
      _assertActivationEpoch(sdk, generation);
      activated = true;
    } finally {
      if (activationClock != null) {
        unawaited(
          appendDebugEvent(
            id: 'log_arrr_activation_finished',
            message: 'ARRR activation ended',
            fields: {
              'activated': activated,
              'elapsed_ms': activationClock.elapsedMilliseconds,
              if (!activated) 'error_code': failureCode,
              if (!activated && lastStep != null) 'last_phase': lastStep!.name,
            },
          ),
        );
      }
    }
  }

  void _assertActivationEpoch(KomodoDefiSdk? sdk, int generation) {
    _currentNetworkPolicy().assertSupported();
    if (generation != _lifecycleGeneration || !identical(sdk, _sdk)) {
      throw const KdfSwapEngineException(
        'The swap engine changed during asset activation.',
      );
    }
  }

  Future<String> getLtcDepositAddress() => _getDepositAddress(supportedRel);

  Future<String> getArrrDepositAddress() => _getDepositAddress(supportedBase);

  Future<String> getDepositAddress(SwapAsset asset) {
    return _getDepositAddress(asset.ticker);
  }

  /// Validate the exact reviewed destination with the activated coin before
  /// creating a durable trade. A transport failure is not a valid address.
  Future<void> validateAddress(SwapAsset asset, String address) async {
    try {
      if (address.isEmpty || address.trim() != address) {
        throw const FormatException('Invalid destination.');
      }
      final response = await _rpc(
        KdfSwapPayloads.validateAddress(
          rpcPass: _requireRpcPass(),
          coin: asset.ticker,
          address: address,
        ),
      );
      final result = response['result'];
      if (result is! Map || result['is_valid'] != true) {
        throw const FormatException('Invalid destination.');
      }
    } catch (_) {
      // Backend reasons can contain the original address/RPC request. Only
      // fixed copy crosses this validation boundary.
      throw KdfSwapEngineException(
        'The ${asset.ticker} receiving address could not be validated. Check it before starting the swap.',
      );
    }
  }

  Future<String> _getDepositAddress(String ticker) async {
    _currentNetworkPolicy().assertSupported();
    final sdk = _requireSdk();
    final generation = _lifecycleGeneration;
    final asset = _findAsset(sdk, ticker);
    final pubkeys = await sdk.pubkeys.getPubkeys(asset).catchError((
      Object error,
    ) {
      throw KdfSwapEngineException(
        'Failed to read the $ticker swap address.',
        error,
      );
    });
    _assertWalletEpoch(sdk, generation);
    final activeKeys = pubkeys.keys.where((key) => key.isActiveForSwap);
    final activeKey = activeKeys.isNotEmpty
        ? activeKeys.first
        : (pubkeys.keys.isNotEmpty ? pubkeys.keys.first : null);
    if (activeKey == null) {
      throw KdfSwapEngineException(
        'KDF did not return a $ticker deposit address.',
      );
    }
    return activeKey.address;
  }

  Future<List<SwapOrderbookLevel>> loadArrrLtcAsks() async {
    return (await loadArrrLtcOrderbook()).asks;
  }

  Future<List<SwapOrderbookLevel>> loadAsks(SwapPair pair) async {
    return (await loadOrderbook(pair)).asks;
  }

  Future<List<SwapOrderbookLevel>> loadArrrLtcBids() async {
    return (await loadArrrLtcOrderbook()).bids;
  }

  Future<List<SwapOrderbookLevel>> loadBids(SwapPair pair) async {
    return (await loadOrderbook(pair)).bids;
  }

  Future<KdfOrderbook> loadArrrLtcOrderbook() async {
    return loadOrderbook(SwapPair.arrrLtc);
  }

  Future<KdfOrderbook> loadOrderbook(SwapPair pair) async {
    final generation = _lifecycleGeneration;
    final walletId = _walletId;
    final clock = Stopwatch()..start();
    const peerDiscoveryBudget = Duration(seconds: 8);
    final budget = peerDiscoveryBudget + kdfOrderbookResponseTimeout;

    void checkSession() {
      _currentNetworkPolicy().assertSupported();
      if (generation != _lifecycleGeneration || walletId != _walletId) {
        throw const KdfSwapEngineException(
          'The swap engine changed while loading the market.',
        );
      }
    }

    Future<Map<String, dynamic>> marketRpc(Map<String, dynamic> payload) async {
      checkSession();
      final remaining = budget - clock.elapsed;
      if (remaining <= Duration.zero) {
        throw const KdfSwapEngineException(
          'The swap network is still connecting. Try refreshing the market.',
        );
      }
      final timeout = payload['method'] == 'orderbook'
          ? kdfOrderbookResponseTimeout
          : peerDiscoveryBudget;
      final response = await _rpc(payload).timeout(
        remaining < timeout ? remaining : timeout,
        onTimeout: () => throw const KdfSwapEngineException(
          'The swap engine did not respond. Try refreshing the market.',
        ),
      );
      checkSession();
      return response;
    }

    Future<bool> hasPeers() async {
      final response = await marketRpc({
        'method': 'get_directly_connected_peers',
        'userpass': _requireRpcPass(),
      });
      final peers = response['result'];
      if (peers is! Map) {
        throw const KdfSwapEngineException(
          'The swap engine returned an invalid peer list.',
        );
      }
      return peers.isNotEmpty;
    }

    Future<void> pause(Duration delay) async {
      final remaining = budget - clock.elapsed;
      if (remaining > Duration.zero) {
        await Future<void>.delayed(delay < remaining ? delay : remaining);
      }
      checkSession();
    }

    // A running local RPC server is not evidence that a market relay connected.
    // Never label a disconnected engine's empty cache as an empty market.
    var connected = false;
    for (var attempt = 0; attempt < 16; attempt += 1) {
      if (await hasPeers()) {
        connected = true;
        break;
      }
      _subscribedOrderbooks.remove(pair);
      if (attempt < 15) {
        await pause(const Duration(milliseconds: 500));
      }
    }
    if (!connected) {
      throw const KdfSwapEngineException(
        'The swap network is still connecting. Try refreshing the market.',
      );
    }

    // The first request subscribes to this pair. Allow the first relay snapshot
    // to arrive; later refreshes of a connected empty market return promptly.
    final attempts = _subscribedOrderbooks.contains(pair) ? 1 : 4;
    for (var attempt = 0; ; attempt += 1) {
      final response = await marketRpc(
        KdfSwapPayloads.orderbook(
          rpcPass: _requireRpcPass(),
          base: pair.baseTicker,
          rel: pair.relTicker,
        ),
      );
      _assertMarketNetwork(response, pair);
      final book = parseKdfOrderbook(response);
      if (!await hasPeers()) {
        _subscribedOrderbooks.remove(pair);
        throw const KdfSwapEngineException(
          'The swap network disconnected. Try refreshing the market.',
        );
      }
      if (!book.isEmpty || attempt == attempts - 1) {
        _subscribedOrderbooks.add(pair);
        return book;
      }
      await pause(const Duration(milliseconds: 1500));
    }
  }

  Future<Map<String, dynamic>> tradePreimageForBuy(SwapPlan plan) {
    return tradePreimageForBuyPair(plan, pair: SwapPair.arrrLtc);
  }

  Future<Map<String, dynamic>> tradePreimageForBuyPair(
    SwapPlan plan, {
    required SwapPair pair,
  }) {
    return tradePreimageForPlan(plan, pair: pair);
  }

  Future<Map<String, dynamic>> tradePreimageForPlan(
    SwapPlan plan, {
    required SwapPair pair,
  }) {
    if (plan.marketArrrAmount <= Decimal.zero ||
        plan.marketRelAmount <= Decimal.zero) {
      throw const KdfSwapEngineException(
        'Cannot estimate fees for an empty trade.',
      );
    }
    final price = _divide(
      plan.marketRelAmount,
      plan.marketArrrAmount,
      scale: 16,
    );
    return _rpc(
      KdfSwapPayloads.tradePreimage(
        rpcPass: _requireRpcPass(),
        base: pair.baseTicker,
        rel: pair.relTicker,
        swapMethod: plan.side == SwapSide.buyArrr ? 'buy' : 'sell',
        volume: plan.marketArrrAmount.toString(),
        price: price.toString(),
      ),
    );
  }

  Future<String> startMarketBuy(SwapPlan plan) async {
    return startMarketBuyPair(plan, pair: SwapPair.arrrLtc);
  }

  Future<Map<String, dynamic>> tradePreimageForLimit({
    required SwapSide side,
    required SwapPair pair,
    required Decimal amount,
    required Decimal priceRelPerArrr,
  }) {
    if (amount <= Decimal.zero || priceRelPerArrr <= Decimal.zero) {
      throw const KdfSwapEngineException(
        'Limit order amount and price must be positive.',
      );
    }
    final isBuy = side == SwapSide.buyArrr;
    return _rpc(
      KdfSwapPayloads.tradePreimage(
        rpcPass: _requireRpcPass(),
        base: isBuy ? pair.relTicker : pair.baseTicker,
        rel: isBuy ? pair.baseTicker : pair.relTicker,
        swapMethod: 'setprice',
        volume: amount.toString(),
        price: isBuy
            ? _inversePrice(priceRelPerArrr)
            : priceRelPerArrr.toString(),
      ),
    );
  }

  Future<Map<String, dynamic>> tradePreimageForLeg(
    SwapExecutionLeg leg, {
    required SwapSide side,
    required SwapPair pair,
  }) => leg.isMaker
      ? tradePreimageForLimit(
          side: side,
          pair: pair,
          amount: leg.payAmount(side),
          priceRelPerArrr: leg.priceRelPerArrr,
        )
      : _rpc(
          KdfSwapPayloads.tradePreimage(
            rpcPass: _requireRpcPass(),
            base: pair.baseTicker,
            rel: pair.relTicker,
            swapMethod: side == SwapSide.buyArrr ? 'buy' : 'sell',
            volume: leg.matchAmounts == null
                ? leg.arrrAmount.toString()
                : kdfFraction(leg.matchAmounts!.arrr),
            price: leg.matchAmounts == null
                ? _fractionPrice(leg.relAmount, leg.arrrAmount)
                : kdfFraction(leg.matchAmounts!.price),
          ),
        );

  Future<String> startExecutionLeg(
    SwapExecutionLeg leg, {
    required SwapSide side,
    required SwapPair pair,
  }) async {
    if (leg.arrrAmount <= Decimal.zero ||
        leg.relAmount <= Decimal.zero ||
        leg.priceRelPerArrr <= Decimal.zero) {
      throw const KdfSwapEngineException(
        'Order amount and price must be positive.',
      );
    }
    if (leg.isMaker) {
      if (side == SwapSide.sellArrr) {
        return placeSellLimit(
          arrrAmount: leg.arrrAmount,
          priceLtcPerArrr: leg.priceRelPerArrr,
          pair: pair,
        );
      }
      final response = await _rpc(
        KdfSwapPayloads.setOrder(
          rpcPass: _requireRpcPass(),
          base: pair.relTicker,
          rel: pair.baseTicker,
          price: _inversePrice(leg.priceRelPerArrr),
          volume: leg.relAmount.toString(),
        ),
      );
      return _uuidFromResponse(response, 'order');
    }
    final id = leg.orderId;
    if (id == null || id.isEmpty) {
      throw const KdfSwapEngineException(
        'The selected maker offer is missing.',
      );
    }
    final response = await _rpc(
      KdfSwapPayloads.immediateTrade(
        rpcPass: _requireRpcPass(),
        base: pair.baseTicker,
        rel: pair.relTicker,
        method: side == SwapSide.buyArrr
            ? KdfTradeMethod.buy
            : KdfTradeMethod.sell,
        volume: leg.matchAmounts == null
            ? leg.arrrAmount.toString()
            : kdfFraction(leg.matchAmounts!.arrr),
        price: leg.matchAmounts == null
            ? _fractionPrice(leg.relAmount, leg.arrrAmount)
            : kdfFraction(leg.matchAmounts!.price),
        orderId: id,
      ),
    );
    return _uuidFromResponse(response, 'order');
  }

  /// A reserve estimate; signed withdrawal fee details are authoritative.
  Future<Decimal> estimateWithdrawalFee(SwapAsset asset) async {
    final response = await _rpc({
      'method': 'get_trade_fee',
      'userpass': _requireRpcPass(),
      'coin': asset.ticker,
    });
    final result = response['result'];
    final amount = result is Map ? kdfDecimal(result['amount']) : null;
    if (result is! Map ||
        result['coin']?.toString().toUpperCase() !=
            asset.ticker.toUpperCase() ||
        amount == null ||
        amount < Decimal.zero) {
      throw const KdfSwapEngineException(
        'The engine did not return a usable withdrawal fee estimate.',
      );
    }
    return amount;
  }

  Future<Decimal> estimateArrrWithdrawalFee(String destination) {
    // KDF applies a fixed fee to Ironwood outputs even when the coin specifies
    // a different fee. get_trade_fee reports the coin's configured fee.
    final address = destination.toLowerCase();
    if (address.startsWith('pirate1') ||
        address.startsWith('pirate-test1') ||
        address.startsWith('pirate-regtest1')) {
      return Future.value(Decimal.parse('0.0001'));
    }
    return estimateWithdrawalFee(SwapAsset.arrr);
  }

  Future<String> startMarketBuyPair(
    SwapPlan plan, {
    required SwapPair pair,
  }) async {
    if (!plan.hasMarketFill) {
      throw const KdfSwapEngineException(
        'Market buy requested with no market-fill plan.',
      );
    }
    final response = await _rpc(
      KdfSwapPayloads.immediateTrade(
        rpcPass: _requireRpcPass(),
        base: pair.baseTicker,
        rel: pair.relTicker,
        volume: plan.marketArrrAmount.toString(),
        price: _divide(
          plan.marketRelAmount,
          plan.marketArrrAmount,
          scale: 16,
        ).toString(),
        method: KdfTradeMethod.buy,
      ),
    );
    return _uuidFromResponse(response, 'swap');
  }

  Future<String> placeRemainderBuyLimit(SwapPlan plan) async {
    return placeRemainderBuyLimitPair(plan, pair: SwapPair.arrrLtc);
  }

  Future<String> placeRemainderBuyLimitPair(
    SwapPlan plan, {
    required SwapPair pair,
  }) async {
    final limitPrice = plan.limitPriceLtcPerArrr;
    if (limitPrice == null ||
        plan.remainderLtcAmount.compareTo(Decimal.zero) <= 0) {
      throw const KdfSwapEngineException(
        'Limit buy requested with no remainder.',
      );
    }

    final response = await _rpc(
      KdfSwapPayloads.setOrder(
        rpcPass: _requireRpcPass(),
        base: pair.relTicker,
        rel: pair.baseTicker,
        price: _inversePrice(limitPrice),
        volume: plan.remainderLtcAmount.toString(),
      ),
    );
    return _uuidFromResponse(response, 'order');
  }

  Future<String> startMarketSell({
    required Decimal arrrAmount,
    required Decimal expectedLtcAmount,
    SwapPair pair = SwapPair.arrrLtc,
  }) async {
    if (arrrAmount <= Decimal.zero || expectedLtcAmount <= Decimal.zero) {
      throw const KdfSwapEngineException('Market amounts must be positive.');
    }
    final response = await _rpc(
      KdfSwapPayloads.immediateTrade(
        rpcPass: _requireRpcPass(),
        base: pair.baseTicker,
        rel: pair.relTicker,
        volume: arrrAmount.toString(),
        price: _divide(expectedLtcAmount, arrrAmount, scale: 16).toString(),
        method: KdfTradeMethod.sell,
      ),
    );
    return _uuidFromResponse(response, 'swap');
  }

  Future<String> placeSellLimit({
    required Decimal arrrAmount,
    required Decimal priceLtcPerArrr,
    SwapPair pair = SwapPair.arrrLtc,
  }) async {
    final response = await _rpc(
      KdfSwapPayloads.setOrder(
        rpcPass: _requireRpcPass(),
        base: pair.baseTicker,
        rel: pair.relTicker,
        price: priceLtcPerArrr.toString(),
        volume: arrrAmount.toString(),
      ),
    );
    return _uuidFromResponse(response, 'order');
  }

  Future<void> cancelOrder(String uuid) async {
    await _rpc(
      KdfSwapPayloads.cancelOrder(rpcPass: _requireRpcPass(), uuid: uuid),
    );
  }

  Future<String> modifyBuyLimitOrder({
    required String existingUuid,
    required Decimal newPriceLtcPerArrr,
    required Decimal ltcVolume,
    SwapPair pair = SwapPair.arrrLtc,
  }) async {
    await cancelOrder(existingUuid);
    final response = await _rpc(
      KdfSwapPayloads.setOrder(
        rpcPass: _requireRpcPass(),
        base: pair.relTicker,
        rel: pair.baseTicker,
        price: _inversePrice(newPriceLtcPerArrr),
        volume: ltcVolume.toString(),
      ),
    );
    return _uuidFromResponse(response, 'order');
  }

  Future<String> modifySellLimitOrder({
    required String existingUuid,
    required Decimal newPriceLtcPerArrr,
    required Decimal arrrVolume,
    SwapPair pair = SwapPair.arrrLtc,
  }) async {
    await cancelOrder(existingUuid);
    final response = await _rpc(
      KdfSwapPayloads.setOrder(
        rpcPass: _requireRpcPass(),
        base: pair.baseTicker,
        rel: pair.relTicker,
        price: newPriceLtcPerArrr.toString(),
        volume: arrrVolume.toString(),
      ),
    );
    return _uuidFromResponse(response, 'order');
  }

  Future<Map<String, dynamic>> swapStatus(String uuid) {
    return _rpc(
      KdfSwapPayloads.swapStatus(rpcPass: _requireRpcPass(), uuid: uuid),
    );
  }

  Future<KdfSwapExecution> inspectSwap(String uuid) async {
    try {
      final response = await swapStatus(uuid);
      final execution = KdfSwapExecution.fromResponse(response, uuid: uuid);
      if (execution.uuid != uuid) {
        throw const KdfSwapEngineException(
          'The swap status did not match the requested execution.',
        );
      }
      if (execution.phase == KdfSwapPhase.refunded) {
        if (execution.myCoin == null || execution.refundTxHash == null) {
          return execution;
        }
        final refunds = await _findHistoryTransactions(
          execution.myCoin!,
          (transaction) =>
              transaction['coin'] == execution.myCoin &&
              transaction['tx_hash']?.toString().toLowerCase() ==
                  execution.refundTxHash,
        );
        return execution.withSettlement(
          refundConfirmed:
              refunds.length == 1 &&
              (_verifiedBalanceChange(refunds.single.transaction) ??
                      Decimal.zero) >
                  Decimal.zero &&
              _historyIsConfirmed(
                refunds.single.transaction,
                refunds.single.currentHeight,
              ),
        );
      }
      if (!execution.isSuccessful) return execution;
      return await _settlementFromHistory(execution, response);
    } on KdfSwapEngineException catch (error) {
      if (isKdfSwapNotFound(error.cause)) {
        return KdfSwapExecution(uuid: uuid, phase: KdfSwapPhase.notFound);
      }
      rethrow;
    }
  }

  Future<KdfRecoveryStatus> recoveryStatus(
    KdfSwapExecution fill, {
    bool preview = false,
  }) async {
    final response = await _rpc(
      KdfSwapPayloads.recoveryStatus(
        rpcPass: _requireRpcPass(),
        uuid: fill.uuid,
        preview: preview,
      ),
    ).timeout(Duration(seconds: preview ? 90 : 10));
    final result = response['result'];
    if (result is! Map<String, dynamic>) {
      throw const FormatException('Missing swap recovery status.');
    }
    return KdfRecoveryStatus.fromJson(result, fill);
  }

  Future<KdfRecoveryReceipt> recoverFunds(String uuid) async {
    final response = await _rpc(
      KdfSwapPayloads.recoverFunds(rpcPass: _requireRpcPass(), uuid: uuid),
    );
    final result = response['result'];
    if (result is! Map<String, dynamic>) {
      throw const FormatException('Missing swap recovery receipt.');
    }
    return KdfRecoveryReceipt.fromJson(result);
  }

  /// Confirm recovery against the exact transaction and a positive wallet
  /// credit. KDF can return a receipt before wallet history indexes the send.
  Future<KdfSwapExecution> observeRecoveredFill(
    KdfSwapExecution fill,
    KdfRecoveryReceipt receipt,
  ) async {
    if (receipt.action == KdfRecoveryAction.spentOtherPayment) {
      if (receipt.coin != fill.otherCoin) return fill;
      final claim = await _settlementFromHistory(
        fill.withSettlement(
          phase: KdfSwapPhase.succeeded,
          receiveTxHash: receipt.txHash,
          receiveConfirmed: false,
        ),
        const {},
      );
      return claim.receiveConfirmed ? claim : fill;
    }
    if (receipt.coin != fill.myCoin || fill.myAmount == null) return fill;
    final history = await _findHistoryTransactions(
      receipt.coin,
      (transaction) =>
          transaction['coin'] == receipt.coin &&
          transaction['tx_hash']?.toString().toLowerCase() == receipt.txHash,
    );
    if (history.length != 1) return fill;
    final record = history.single;
    final credit = _verifiedBalanceChange(record.transaction);
    if (credit == null ||
        credit <= Decimal.zero ||
        credit > fill.myAmount! ||
        !_historyIsConfirmed(record.transaction, record.currentHeight)) {
      return fill;
    }
    return fill.withSettlement(
      phase: KdfSwapPhase.refunded,
      refundConfirmed: true,
    );
  }

  /// Confirms that both outgoing transactions of a V1 taker fill debited this
  /// wallet. A local send event, an unmined transaction, or a credit cannot
  /// release the funding gate for another fill.
  Future<bool> hasConfirmedTakerFunding(
    KdfSwapExecution fill,
    SwapFeeAssessment approved,
  ) async {
    if (fill.phase != KdfSwapPhase.settling && !fill.isSuccessful) return false;
    final debits = await confirmedTakerDebits(fill, approved.payAsset);
    return debits != null &&
        fill.myAmount! <= approved.executedPayAmount &&
        debits.protocol >= approved.protocolFee.amount &&
        debits.payment + debits.protocol <=
            approved.requiredPayAmount - approved.appFee.amount;
  }

  /// Confirmed wallet debits, inclusive of miner fees, for a V1 taker's
  /// separate payment and protocol fee transactions.
  Future<({Decimal payment, Decimal protocol})?> confirmedTakerDebits(
    KdfSwapExecution fill,
    SwapAsset payAsset,
  ) async {
    final payment = fill.takerPaymentTxHash;
    final fee = fill.protocolFeeTxHash;
    final principal = fill.myAmount;
    final coin = payAsset.ticker;
    if (fill.role != 'taker' ||
        fill.myCoin?.toUpperCase() != coin.toUpperCase() ||
        !(fill.isSuccessful ||
            fill.phase == KdfSwapPhase.settling ||
            fill.phase == KdfSwapPhase.refundPending ||
            fill.phase == KdfSwapPhase.refunded) ||
        payment == null ||
        fee == null ||
        payment == fee ||
        principal == null ||
        principal <= Decimal.zero) {
      return null;
    }

    Future<Decimal?> confirmedDebit(String hash) async {
      final matches = await _findHistoryTransactions(
        coin,
        (transaction) =>
            transaction['coin'] == coin &&
            transaction['tx_hash']?.toString().toLowerCase() == hash,
      );
      if (matches.length != 1) return null;
      final row = matches.single;
      final debit = _verifiedBalanceChange(row.transaction);
      return debit != null &&
              debit < Decimal.zero &&
              debit == debit.truncate(scale: payAsset.decimals) &&
              _historyIsConfirmed(row.transaction, row.currentHeight)
          ? -debit
          : null;
    }

    final paid = await confirmedDebit(payment);
    if (paid == null || paid < principal) return null;
    final protocolDebit = await confirmedDebit(fee);
    return protocolDebit == null
        ? null
        : (payment: paid, protocol: protocolDebit);
  }

  Future<KdfSwapExecution> _settlementFromHistory(
    KdfSwapExecution execution,
    Map<String, dynamic> response,
  ) async {
    Decimal? netReceived;
    Decimal? receiveFee;
    String? receiveHash;
    var receiveConfirmed = false;
    final receiveCoin = execution.otherCoin;
    final grossReceived = execution.otherAmount;
    if (receiveCoin != null && grossReceived != null) {
      final redemptionHex = _redemptionHex(response, execution.role);
      final matching = await _findHistoryTransactions(receiveCoin, (
        transaction,
      ) {
        if (transaction['coin'] != receiveCoin) return false;
        final hash = transaction['tx_hash']?.toString().toLowerCase();
        return execution.receiveTxHash != null
            ? hash == execution.receiveTxHash
            : redemptionHex != null &&
                  transaction['tx_hex']?.toString().toLowerCase() ==
                      redemptionHex;
      });
      if (matching.length == 1) {
        final transaction = matching.single.transaction;
        final credit = _verifiedBalanceChange(transaction);
        final hash = transaction['tx_hash'];
        if (credit != null &&
            credit > Decimal.zero &&
            credit <= grossReceived &&
            hash is String &&
            RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(hash)) {
          netReceived = credit;
          receiveFee = grossReceived - credit;
          receiveHash = hash.toLowerCase();
          receiveConfirmed = _historyIsConfirmed(
            transaction,
            matching.single.currentHeight,
          );
        }
      }
    }

    Decimal? protocolFee;
    final payCoin = execution.myCoin;
    if (execution.role == 'taker' &&
        execution.protocolFee == null &&
        execution.protocolFeeTxHash != null &&
        payCoin != null) {
      final matching = await _findHistoryTransactions(
        payCoin,
        (transaction) =>
            transaction['coin'] == payCoin &&
            transaction['tx_hash']?.toString().toLowerCase() ==
                execution.protocolFeeTxHash,
      );
      if (matching.length == 1) {
        final transaction = matching.single.transaction;
        final debit = _verifiedBalanceChange(transaction);
        if (debit != null &&
            debit < Decimal.zero &&
            _historyIsConfirmed(transaction, matching.single.currentHeight)) {
          final fee = _protocolPaymentMinerFee(transaction, payCoin);
          if (fee != null && fee >= Decimal.zero && -debit >= fee) {
            protocolFee = -debit - fee;
          }
        }
      }
    }
    return execution.withSettlement(
      netReceivedAmount: netReceived,
      receiveNetworkFee: receiveFee,
      receiveTxHash: receiveHash,
      protocolFee: protocolFee,
      receiveConfirmed: receiveConfirmed,
    );
  }

  static Decimal? _protocolPaymentMinerFee(
    Map<String, dynamic> transaction,
    String coin,
  ) {
    final details = transaction['fee_details'];
    if (details is Map) {
      final feeCoin = details['coin'];
      return feeCoin == null || feeCoin == coin
          ? kdfDecimal(details['amount'])
          : null;
    }
    if (details != null || coin.toUpperCase() != supportedBase) return null;
    final shieldedFee = kdfDecimal(transaction['transaction_fee']);
    // Reloaded records its own send fees, but a rebuilt wallet database can
    // rediscover the send without its fee record. Zero means unknown there;
    // a current fee quote cannot establish what a past transaction paid.
    return shieldedFee != null && shieldedFee > Decimal.zero
        ? shieldedFee
        : null;
  }

  Future<Map<String, dynamic>> _transactionHistory(
    String coin, {
    Object? fromId,
  }) => _rpc({
    'method': coin.toUpperCase() == supportedBase
        ? 'z_coin_tx_history'
        : 'my_tx_history',
    'mmrpc': '2.0',
    'userpass': _requireRpcPass(),
    'params': {
      'coin': coin,
      'limit': 100,
      if (fromId != null) 'paging_options': {'FromId': fromId},
    },
  });

  /// Search local indexed history using the RPC's typed cursor. Missing or
  /// exhausted indexes, repeated cursors and the bounded search limit are all
  /// inconclusive; none authorises substituting quoted amounts or a new tx.
  Future<List<({Map<String, dynamic> transaction, int? currentHeight})>>
  _findHistoryTransactions(
    String coin,
    bool Function(Map<String, dynamic> transaction) matches,
  ) async {
    Object? cursor;
    final visited = <Object>{};
    try {
      for (var pageNumber = 0; pageNumber < 20; pageNumber += 1) {
        final result = (await _transactionHistory(
          coin,
          fromId: cursor,
        ))['result'];
        if (result is! Map || result['transactions'] is! List) return const [];
        final transactions = (result['transactions'] as List)
            .whereType<Map<dynamic, dynamic>>()
            .map(Map<String, dynamic>.from)
            .toList(growable: false);
        if (transactions.isEmpty) return const [];
        final found = transactions.where(matches).toList(growable: false);
        if (found.isNotEmpty) {
          final height = int.tryParse('${result['current_block']}');
          return [
            for (final transaction in found)
              (transaction: transaction, currentHeight: height),
          ];
        }
        final total = int.tryParse('${result['total']}');
        final skipped = int.tryParse('${result['skipped']}');
        if (total != null &&
            skipped != null &&
            skipped + transactions.length >= total) {
          return const [];
        }
        final next = transactions.last['internal_id'];
        final validCursor = coin.toUpperCase() == supportedBase
            ? next is int
            : next is String &&
                  next.length.isEven &&
                  RegExp(r'^[a-fA-F0-9]+$').hasMatch(next);
        if (!validCursor || !visited.add(next as Object)) return const [];
        cursor = next;
      }
    } catch (_) {
      // History is optional on older engines, and may still be indexing.
    }
    return const [];
  }

  static Decimal? _verifiedBalanceChange(Map<String, dynamic> transaction) {
    final spent = kdfDecimal(transaction['spent_by_me']);
    final received = kdfDecimal(transaction['received_by_me']);
    final change = kdfDecimal(transaction['my_balance_change']);
    if (spent == null ||
        received == null ||
        change == null ||
        spent < Decimal.zero ||
        received < Decimal.zero ||
        received - spent != change) {
      return null;
    }
    return change;
  }

  static bool _historyIsConfirmed(
    Map<String, dynamic> transaction,
    int? currentHeight,
  ) {
    final height = int.tryParse('${transaction['block_height']}');
    final confirmations = int.tryParse('${transaction['confirmations']}');
    return currentHeight != null &&
        height != null &&
        height > 0 &&
        currentHeight >= height &&
        confirmations != null &&
        confirmations == currentHeight - height + 1;
  }

  /// V2 events carry bytes rather than a chain-independent transaction hash.
  /// Match only an exact history transaction; never guess a hash algorithm for
  /// Zcash-family transactions. Keep signed bytes out of the public projection.
  static String? _redemptionHex(Map<String, dynamic> response, String? role) {
    final result = response['result'];
    if (result is! Map) return null;
    final data = result['swap_data'] ?? result['data'];
    if (data is! Map || data['events'] is! List) return null;
    final eventName = role == 'maker'
        ? 'TakerPaymentSpent'
        : 'MakerPaymentSpent';
    final field = role == 'maker'
        ? 'taker_payment_spend'
        : 'maker_payment_spend';
    for (final record in (data['events'] as List).reversed) {
      final event = record is Map ? record['event'] ?? record : record;
      if (event is! Map) continue;
      final details = event[eventName];
      final hex = details is Map ? details[field] : null;
      if (hex is String &&
          hex.length.isEven &&
          RegExp(r'^[a-fA-F0-9]+$').hasMatch(hex)) {
        return hex.toLowerCase();
      }
    }
    return null;
  }

  Future<KdfOrderSnapshot> inspectOrder(String uuid) async {
    final response = await _rpc(
      KdfSwapPayloads.orderStatus(rpcPass: _requireRpcPass(), uuid: uuid),
    );
    return KdfOrderSnapshot.fromResponse(response, uuid: uuid);
  }

  /// Only include makers whose complete set of started swaps can be
  /// compared with the fills accounted for by the wallet.
  Future<Map<String, KdfOrderSnapshot>> cancellableMakerOrders() async {
    final response = await myOrders();
    final result = response['result'];
    final makers = result is Map ? result['maker_orders'] : null;
    final orders = <String, KdfOrderSnapshot>{};
    if (makers is! Map) return orders;
    for (final entry in makers.entries) {
      final uuid = entry.key;
      final order = entry.value;
      if (uuid is! String ||
          uuid.isEmpty ||
          order is! Map ||
          order['uuid'] != uuid ||
          order['cancellable'] != true ||
          order['matches'] is! Map ||
          order['started_swaps'] is! List) {
        continue;
      }
      final started = order['started_swaps'] as List;
      final matches = order['matches'] as Map;
      if (started.any((id) => id is! String || id.isEmpty) ||
          started.toSet().length != started.length ||
          matches.values.any(
            (match) =>
                match is! Map ||
                match['connected'] == null ||
                match['request'] is! Map ||
                !started.contains((match['request'] as Map)['uuid']),
          )) {
        continue;
      }
      final snapshot = KdfOrderSnapshot.fromResponse({
        'type': 'Maker',
        'order': order,
      }, uuid: uuid);
      final volume = snapshot.originalVolume;
      final remaining = snapshot.remainingVolume;
      if (volume != null &&
          volume > Decimal.zero &&
          remaining != null &&
          remaining >= Decimal.zero &&
          remaining <= volume &&
          (started.isNotEmpty || remaining == volume)) {
        orders[uuid] = snapshot;
      }
    }
    return orders;
  }

  /// Creates signed bytes only. Persist this record before broadcasting; a
  /// timeout must reconcile/rebroadcast these same bytes, never build a new tx.
  Future<PreparedKdfWithdrawal> prepareWithdrawal({
    required SwapAsset asset,
    required String address,
    Decimal? amount,
    bool max = false,
  }) async {
    final response = await _rpc(
      KdfSwapPayloads.withdraw(
        rpcPass: _requireRpcPass(),
        coin: asset.ticker,
        to: address,
        amount: amount,
        max: max,
      ),
    );
    return PreparedKdfWithdrawal.fromResponse(
      response,
      coin: asset.ticker,
      address: address,
      requestedAmount: amount,
    );
  }

  Future<String> broadcastWithdrawal(PreparedKdfWithdrawal prepared) async {
    final response = await _rpc(
      KdfSwapPayloads.broadcast(
        rpcPass: _requireRpcPass(),
        coin: prepared.coin,
        txHex: prepared.txHex,
        txJson: prepared.txJson,
      ),
    );
    final result = response['result'];
    final hash = (result is Map ? result['tx_hash'] : response['tx_hash'])
        ?.toString();
    if (hash?.toLowerCase() != prepared.txHash.toLowerCase()) {
      // Do not claim the transfer failed: the node may have accepted it. The
      // persisted transaction must be reconciled before any replacement.
      throw const KdfSwapEngineException(
        'Broadcast acknowledgement could not be verified. Check the saved transaction before retrying.',
      );
    }
    return prepared.txHash;
  }

  Future<KdfWithdrawalObservation> withdrawalStatus(
    PreparedKdfWithdrawal prepared,
  ) async {
    try {
      final response = await _rpc(
        KdfSwapPayloads.rawTransaction(
          rpcPass: _requireRpcPass(),
          coin: prepared.coin,
          txHash: prepared.txHash,
        ),
      );
      final result = response['result'];
      final hex = result is Map ? result['tx_hex'] : null;
      if (hex is! String || hex.toLowerCase() != prepared.txHex.toLowerCase()) {
        return KdfWithdrawalObservation.unknown;
      }
      try {
        final records = await _findHistoryTransactions(
          prepared.coin,
          (transaction) =>
              transaction['coin'] == prepared.coin &&
              transaction['tx_hash']?.toString().toLowerCase() ==
                  prepared.txHash.toLowerCase(),
        );
        if (records.length == 1) {
          final transaction = records.single.transaction;
          if (_historyIsConfirmed(transaction, records.single.currentHeight)) {
            return KdfWithdrawalObservation.confirmed;
          }
        }
      } catch (_) {
        // Older engines/coins may not expose indexed history. An observed
        // broadcast is not a confirmed delivery in that case.
      }
      return KdfWithdrawalObservation.broadcast;
    } catch (_) {
      // Absence in one backend, indexing lag, and a transport failure are all
      // inconclusive. None proves the transaction was never broadcast.
      return KdfWithdrawalObservation.unknown;
    }
  }

  Future<Map<String, dynamic>> myOrders() {
    return _rpc(KdfSwapPayloads.myOrders(rpcPass: _requireRpcPass()));
  }

  Future<Decimal> ltcBalance() => coinBalance(SwapAsset.ltc);

  Future<Decimal> arrrBalance() => coinBalance(SwapAsset.arrr);

  Future<Decimal> coinBalance(SwapAsset asset) async {
    final generation = _lifecycleGeneration;
    final sdk = _sdk;
    await activateAsset(asset);
    _assertActivationEpoch(sdk, generation);
    return spendableTradingBalance(asset);
  }

  /// Reads the active trading account directly. The SDK's display balance
  /// may come from cached pubkeys, including while a confirmed spend settles.
  Future<Decimal> spendableTradingBalance(SwapAsset asset) async {
    final spendable = switch (asset) {
      SwapAsset.arrr => await _shieldedTradingBalance(),
      SwapAsset.ltc => await _utxoTradingBalance(asset, "m/44'/2'/0'/0/0"),
      SwapAsset.varrr => await _utxoTradingBalance(asset, "m/44'/141'/0'/0/0"),
    };
    if (spendable == null ||
        spendable < Decimal.zero ||
        spendable != spendable.truncate(scale: asset.decimals)) {
      throw const KdfSwapEngineException(
        'Could not verify the spendable trading balance.',
      );
    }
    return spendable;
  }

  Future<Decimal?> _shieldedTradingBalance() async {
    final response = await _rpc({
      'method': 'my_balance',
      'userpass': _requireRpcPass(),
      'coin': supportedBase,
    });
    final balance = response['result'] ?? response;
    return balance is Map && balance['coin'] == supportedBase
        ? kdfDecimal(balance['balance'])
        : null;
  }

  // The legacy balance RPC also asks for an Iguana address, which fails for
  // UTXO coins enabled in HD mode. KDF funds swaps from the activated address
  // (account 0, first external address in Stashi), not the whole HD account.
  Future<Decimal?> _utxoTradingBalance(
    SwapAsset asset,
    String tradingPath,
  ) async {
    final generation = _lifecycleGeneration;
    final rpcPass = _requireRpcPass();
    final clock = Stopwatch()..start();
    const timeout = Duration(seconds: 20);

    Future<Map<String, dynamic>> taskRpc(
      String action,
      Map<String, dynamic> params,
    ) {
      if (generation != _lifecycleGeneration) {
        throw const KdfSwapEngineException(
          'The swap engine changed during the balance request.',
        );
      }
      return _rpc({
        'method': 'task::account_balance::$action',
        'mmrpc': '2.0',
        'userpass': rpcPass,
        'params': params,
      });
    }

    final started = await taskRpc('init', {
      'coin': asset.ticker,
      'account_index': 0,
    }).timeout(timeout);
    final task = started['result'];
    final taskId = task is Map ? task['task_id'] : null;
    if (taskId is! int || taskId < 0) return null;

    var finished = false;
    try {
      while (clock.elapsed < timeout) {
        final response = await taskRpc('status', {
          'task_id': taskId,
          'forget_if_finished': true,
        }).timeout(timeout - clock.elapsed);
        final result = response['result'];
        if (result is! Map) return null;
        switch (result['status']) {
          case 'Ok':
            finished = true;
            final account = result['details'];
            final addresses = account is Map && account['account_index'] == 0
                ? account['addresses']
                : null;
            if (addresses is! List) return null;
            final matches = addresses.whereType<Map<String, dynamic>>().where(
              (address) => address['derivation_path'] == tradingPath,
            );
            if (matches.length != 1) return null;
            final balances = matches.single['balance'];
            final balance = balances is Map ? balances[asset.ticker] : null;
            return balance is Map ? kdfDecimal(balance['spendable']) : null;
          case 'Error':
            finished = true;
            return null;
          case 'InProgress':
            await Future<void>.delayed(const Duration(milliseconds: 400));
          default:
            return null;
        }
      }
      return null;
    } finally {
      if (!finished && generation == _lifecycleGeneration) {
        try {
          await taskRpc('cancel', {
            'task_id': taskId,
          }).timeout(const Duration(seconds: 2));
        } catch (_) {
          // The task may have completed or the engine may be shutting down.
        }
      }
    }
  }

  Future<Decimal> relBalance(SwapPair pair) => coinBalance(pair.relAsset);

  Future<Map<String, dynamic>> withdrawArrrToWallet({
    required String address,
    required Decimal amount,
  }) {
    return _rpc(
      KdfSwapPayloads.withdraw(
        rpcPass: _requireRpcPass(),
        coin: supportedBase,
        to: address,
        amount: amount,
      ),
    );
  }

  Future<Map<String, dynamic>> withdrawAllArrrToWallet({
    required String address,
  }) {
    return _rpc(
      KdfSwapPayloads.withdraw(
        rpcPass: _requireRpcPass(),
        coin: supportedBase,
        to: address,
        max: true,
      ),
    );
  }

  Future<Map<String, dynamic>> withdrawLtc({
    required String address,
    required Decimal amount,
  }) {
    return withdrawAsset(
      asset: SwapAsset.ltc,
      address: address,
      amount: amount,
    );
  }

  Future<Map<String, dynamic>> withdrawAsset({
    required SwapAsset asset,
    required String address,
    required Decimal amount,
  }) {
    return _rpc(
      KdfSwapPayloads.withdraw(
        rpcPass: _requireRpcPass(),
        coin: asset.ticker,
        to: address,
        amount: amount,
      ),
    );
  }

  Future<Map<String, dynamic>> withdrawAllLtc({required String address}) {
    return withdrawAllAsset(asset: SwapAsset.ltc, address: address);
  }

  Future<Map<String, dynamic>> withdrawAllAsset({
    required SwapAsset asset,
    required String address,
  }) {
    return _rpc(
      KdfSwapPayloads.withdraw(
        rpcPass: _requireRpcPass(),
        coin: asset.ticker,
        to: address,
        max: true,
      ),
    );
  }

  Future<void> dispose() async {
    _lifecycleGeneration += 1;
    _startup = null;
    _startupWalletId = null;
    _startupNetworkPolicy = null;
    await _disposeSdk();
  }

  /// Finish stopping current and in-flight SDK sessions before applying a new
  /// transport. SDK disposal alone starts an unawaited desktop process stop.
  Future<void> stopForTransportChange() =>
      _stopping ??= _stopSessions().whenComplete(() => _stopping = null);

  Future<void> _stopSessions() async {
    _assertShutdownVerified();
    final pending = _pendingStartups.toList();
    await Future.wait([
      dispose(),
      for (final startup in pending) startup.catchError((Object _) {}),
    ]);
    // A failed startup can retain an SDK whose shutdown was unverified.
    _assertShutdownVerified();
    for (final sdk in _ownedFrameworks.keys.toList()) {
      await _signOutAndDispose(sdk);
    }
  }

  /// Close the engine before the desktop process exits. A warmup that has
  /// already started must finish cancelling its SDK before the window closes.
  Future<void> shutdown() => _shutdown ??= _shutdownForExit();

  Future<void> _shutdownForExit() async {
    _closing = true;
    await stopForTransportChange();
  }

  Future<void> _disposeSdk() async {
    final pendingDisposal = _sdkDisposal;
    if (pendingDisposal != null) return pendingDisposal;
    final sdk = _sdk;
    _sdk = null;
    _walletId = null;
    _arrrActivationProgress.value = null;
    _rpcPassword = null;
    _arrrScan = null;
    _swapServers = null;
    _networkPolicy = null;
    final activations = _assetActivations.values.toList();
    _assetActivations.clear();
    final updates = _activationUpdates.toList();
    _subscribedOrderbooks.clear();
    _runtimeVerification = null;
    if (sdk == null && activations.isEmpty && updates.isEmpty) {
      final stop = _stopForTesting;
      if (stop != null) await _stopFramework(stop);
      return;
    }
    final disposal = () async {
      try {
        // Let the SDK finish its activation-stream cleanup before disposing
        // the manager. Its pinned dispose completes pending attempts as errors.
        await Future.wait([
          for (final update in updates) update.cancel(),
          for (final activation in activations)
            activation.catchError((Object _) {}),
        ]);
      } finally {
        if (sdk != null) await _signOutAndDispose(sdk);
      }
    }();
    _sdkDisposal = disposal;
    try {
      await disposal;
    } finally {
      if (identical(_sdkDisposal, disposal)) _sdkDisposal = null;
    }
  }

  Future<void> _signOutAndDispose(KomodoDefiSdk sdk) async {
    final stop = _ownedFrameworks[sdk];
    if (stop != null) {
      await _stopFramework(stop);
    } else {
      await sdk.dispose();
    }
    _ownedFrameworks.remove(sdk);
  }

  void _assertShutdownVerified() {
    if (_unverifiedShutdown) {
      throw const KdfSwapEngineException(
        'The swap engine could not stop. The network setting has not changed.',
      );
    }
  }

  Future<void> _stopFramework(
    Future<kdf_framework.StopStatus> Function() stop,
  ) async {
    _assertShutdownVerified();
    try {
      if ((await stop()).isError) {
        throw const KdfSwapEngineException(
          'The swap engine could not stop. The network setting has not changed.',
        );
      }
    } catch (error) {
      // The pinned desktop SDK forgets its Process even when the stop times
      // out. A later `notRunning` cannot prove that process exited. Keep this
      // participant failed closed until the app process is restarted.
      _unverifiedShutdown = true;
      throw KdfSwapEngineException(
        'The swap engine could not stop. The network setting has not changed.',
        error,
      );
    }
  }

  Future<void> _start(
    String walletId,
    KdfSwapNetworkPolicy policy,
    int generation,
  ) async {
    final clock = DebugLogController.isEnabled ? (Stopwatch()..start()) : null;
    final desktopProcess =
        Platform.isWindows || Platform.isMacOS || Platform.isLinux
        ? _DesktopKdfProcessStatus(clock)
        : null;
    var phase = _KdfStartupPhase.stoppingPreviousSession;
    final phaseTimes = <String, int>{};
    var phaseStartedMs = 0;
    String? failureCode;
    String? startupResult;
    int? platformOsError;
    void observe(_KdfStartupPhase next) {
      if (clock != null) {
        final elapsedMs = clock.elapsedMilliseconds;
        final durationMs = elapsedMs - phaseStartedMs;
        phaseTimes[phase.name] = (phaseTimes[phase.name] ?? 0) + durationMs;
        phaseStartedMs = elapsedMs;
      }
      phase = next;
    }

    if (clock != null) {
      unawaited(
        appendDebugEvent(
          id: 'log_kdf_startup_started',
          message: 'Swap engine startup began',
          fields: {'platform': Platform.operatingSystem},
        ),
      );
    }

    try {
      await _startSession(
        walletId,
        policy,
        generation,
        desktopProcess,
        observe,
      );
    } catch (failure) {
      if (clock != null) {
        final cause = failure is KdfSwapEngineException
            ? failure.cause
            : failure;
        failureCode = switch (cause) {
          kdf_types.AuthException(:final type) => type.name,
          TimeoutException() => 'timeout',
          SocketException() when phase == _KdfStartupPhase.checkingRpcPort =>
            'rpcPortUnavailable',
          SocketException() => 'socket',
          null
              when phase == _KdfStartupPhase.checkingNetwork &&
                  failure is KdfSwapEngineException =>
            'networkPolicy',
          FileSystemException() => 'filesystem',
          PlatformException() => 'platform',
          MissingPluginException() => 'missingPlugin',
          FormatException() => 'format',
          kdf_framework.JsonRpcErrorResponse() ||
          GeneralErrorResponse() => 'rpcError',
          _ => 'unknown',
        };
        if (cause is kdf_types.AuthException) {
          final reported = cause.details?['kdf_error'];
          for (final result in kdf_framework.KdfStartupResult.values) {
            if (reported == result.name) {
              startupResult = result.name;
              break;
            }
          }
        }
        platformOsError = switch (cause) {
          FileSystemException(:final osError) => osError?.errorCode,
          SocketException(:final osError) => osError?.errorCode,
          PlatformException(:final code, :final details)
              when code == 'Unexpected security result code' &&
                  details is int =>
            details,
          _ => null,
        };
      }
      rethrow;
    } finally {
      if (clock != null) {
        observe(phase);
        clock.stop();
        final exitCode = desktopProcess?.lastExitCode;
        unawaited(
          appendDebugEvent(
            id: 'log_kdf_startup_finished',
            message: 'Swap engine startup ended',
            fields: {
              'phase': phase.name,
              'elapsed_ms': phaseStartedMs,
              'phase_ms': phaseTimes,
              if (desktopProcess != null) ...{
                'native_launch_at_ms': desktopProcess.launchTimesMs,
                'native_exit_at_ms': desktopProcess.exitTimesMs,
                'desktop_launch_failure': ?desktopProcess.launchFailure,
                'desktop_launch_os_error': ?desktopProcess.launchOsError,
              },
              'outcome': failureCode != null
                  ? 'failed'
                  : generation == _lifecycleGeneration
                  ? 'ready'
                  : 'superseded',
              'error_code': ?failureCode,
              'kdf_startup_result': ?startupResult,
              'platform_os_error': ?platformOsError,
              'last_process_exit_code': ?exitCode,
              if (_unverifiedShutdown) 'shutdown_unverified': true,
            },
          ),
        );
      }
    }
  }

  Future<void> _startSession(
    String walletId,
    KdfSwapNetworkPolicy policy,
    int generation,
    _DesktopKdfProcessStatus? desktopProcess,
    void Function(_KdfStartupPhase) observe,
  ) async {
    await _disposeSdk();
    if (generation != _lifecycleGeneration) return;

    observe(_KdfStartupPhase.checkingNetwork);
    policy.assertSupported();
    // A Direct-mode background warmup must not launch KDF if the wallet has
    // already switched to Tor but the UI still has the old transport value.
    final walletTransport = await FfiBridge.getTunnel();
    final nativePolicy = KdfSwapNetworkPolicy.forWalletTransport(
      walletTransport,
    );
    if (!_sameNetworkPolicy(policy, nativePolicy)) {
      throw const KdfSwapEngineException(
        'Swaps are paused while the network connection changes.',
      );
    }
    if (generation != _lifecycleGeneration) return;
    if (desktopProcess != null) {
      observe(_KdfStartupPhase.checkingRpcPort);
      await checkDesktopRpcPort(_rpcPort);
      if (generation != _lifecycleGeneration) return;
      observe(_KdfStartupPhase.checkingNetwork);
    }
    _currentNetworkPolicy().assertSupported();
    // The server-list refresh uses a separate direct HTTP client. Keep that
    // request out of Tor wallet sessions and use the local list for KDF.
    observe(_KdfStartupPhase.loadingServers);
    final swapServers = walletTransport is TunnelMode_Tor
        ? await loadKdfSwapServers(download: null)
        : await loadKdfSwapServers();
    if (generation != _lifecycleGeneration) return;
    // KDF is registered with the same seed as the active Stashi Wallet. If a
    // swap gets interrupted, the KDF balances remain recoverable in Komodo
    // Wallet by restoring that same seed.
    observe(_KdfStartupPhase.loadingWalletIdentity);
    var seed = await FfiBridge.exportSeedForKdf(walletId);
    var originalSeed = await FfiBridge.exportSeedRaw(walletId);
    final passwordKey = '$_walletPasswordKeyPrefix.$walletId';
    try {
      final savedPassword = await KeychainOperation.readSwapCredentials.run(
        () => _storage.read(key: passwordKey),
      );
      final wallets = await FfiBridge.listWallets();
      final wallet = wallets.where((meta) => meta.id == walletId).firstOrNull;
      if (wallet == null) {
        throw const KdfSwapEngineException(
          'The swap wallet is no longer available.',
        );
      }
      final scanKey = '$_walletScanStartKeyPrefix.$walletId';
      final storedStart = await KeychainOperation.readSwapState.run(
        () => _storage.read(key: scanKey),
      );
      Future<void> startWith(String password, {String? recoveredPasswordKey}) {
        if (generation != _lifecycleGeneration) return Future.value();
        final int? previousHeight;
        if (storedStart != null) {
          previousHeight = int.tryParse(storedStart) ?? 0;
        } else if (savedPassword != null || recoveredPasswordKey != null) {
          // An existing KDF wallet with no recorded start may have received
          // funds before the birthday configured in Stashi.
          previousHeight = 0;
        } else {
          previousHeight = null;
        }
        final scan = KdfReloadedArrrScan.forWallet(
          wallet,
          previousStartHeight: previousHeight,
        );
        return _startSdkSession(
          walletId: walletId,
          generation: generation,
          policy: policy,
          desktopProcess: desktopProcess,
          observe: observe,
          swapServers: swapServers,
          seed: seed,
          originalSeed: originalSeed,
          walletPassword: password,
          recoveredPasswordKey: recoveredPasswordKey,
          arrrScan: scan,
          saveScanStart: () async {
            final start = (scan.requestedHeight ?? 0).toString();
            if (start != storedStart) {
              await _storage.write(key: scanKey, value: start);
            }
          },
        );
      }

      if (savedPassword != null && savedPassword.isNotEmpty) {
        try {
          await startWith(savedPassword);
          return;
        } on KdfSwapEngineException catch (error) {
          final cause = error.cause;
          if (!Platform.isWindows ||
              generation != _lifecycleGeneration ||
              _unverifiedShutdown ||
              cause is! kdf_types.AuthException ||
              cause.type != kdf_types.AuthExceptionType.walletStartFailed) {
            rethrow;
          }
          final previousPassword = await readLegacyWindowsSwapEntry(
            passwordKey,
          );
          if (previousPassword == null || previousPassword == savedPassword) {
            rethrow;
          }
          // The failed SDK session has already been stopped. A Windows
          // rebrand could leave a newer credential alongside the original.
          await startWith(previousPassword, recoveredPasswordKey: passwordKey);
          return;
        }
      }
      final previousPassword = await readLegacyWindowsSwapEntry(passwordKey);
      if (previousPassword != null) {
        await startWith(previousPassword, recoveredPasswordKey: passwordKey);
      } else {
        final generated = _randomSecret(48);
        if (generation != _lifecycleGeneration) return;
        // Persist before registration so an interruption cannot orphan the
        // encrypted KDF record.
        await _storage.write(key: passwordKey, value: generated);
        await startWith(generated);
      }
    } finally {
      seed = '';
      originalSeed = '';
    }
  }

  Future<void> _startSdkSession({
    required String walletId,
    required int generation,
    required KdfSwapNetworkPolicy policy,
    required _DesktopKdfProcessStatus? desktopProcess,
    required void Function(_KdfStartupPhase) observe,
    required KdfSwapServers swapServers,
    required String seed,
    required String originalSeed,
    required String walletPassword,
    required String? recoveredPasswordKey,
    required KdfReloadedArrrScan arrrScan,
    required Future<void> Function() saveScanStart,
  }) async {
    // Keychain access can leave the earlier port check stale for as long
    // as the prompt is open. Check again before creating the local SDK.
    if (desktopProcess != null) {
      observe(_KdfStartupPhase.checkingRpcPort);
      await checkDesktopRpcPort(_rpcPort);
      if (generation != _lifecycleGeneration) return;
    }
    observe(_KdfStartupPhase.checkingNetwork);
    if (!_sameNetworkPolicy(policy, _currentNetworkPolicy())) {
      throw const KdfSwapEngineException(
        'Swaps are paused while the network connection changes.',
      );
    }
    final rpcPassword = _randomSecret(32);
    final walletName = _kdfWalletName(walletId);
    observe(_KdfStartupPhase.initializingSdk);
    final sdk = KomodoDefiSdk(
      host: LocalConfig(https: false, rpcPassword: rpcPassword),
      onLog: desktopProcess?.observe,
      config: const KomodoDefiSdkConfig(
        defaultAssets: {supportedBase, supportedRel, supportedVarrr},
        preActivateDefaultAssets: false,
        preActivateHistoricalAssets: false,
        preActivateCustomTokenAssets: false,
      ),
    );
    kdf_framework.KomodoDefiFramework? framework;
    _ownedFrameworks[sdk] = () async {
      // Retire auth and its health checks before proving process exit. A check
      // could otherwise restart KDF between stop and disposal.
      await sdk.dispose();
      final activeFramework = framework;
      // SDK initialization builds managers; authentication starts KDF.
      final status =
          await activeFramework?.kdfStop() ??
          kdf_framework.StopStatus.notRunning;
      if (desktopProcess?.allExited == false ||
          activeFramework != null &&
              await activeFramework.kdfMainStatus() !=
                  kdf_framework.MainStatus.notRunning) {
        return kdf_framework.StopStatus.errorStopping;
      }
      if (!status.isError) await activeFramework?.dispose();
      return status;
    };

    try {
      await sdk.initialize();
      // In the pinned SDK ApiClient is the same framework used by auth.
      final client = sdk.client;
      if (client is! kdf_framework.KomodoDefiFramework) {
        throw const KdfSwapEngineException(
          'The bundled swap engine is incompatible. Install the current Stashi testing build with KDF Reloaded before adding swap funds.',
        );
      }
      framework = client;
      if (generation != _lifecycleGeneration) {
        await _signOutAndDispose(sdk);
        return;
      }
      final options = kdf_types.AuthOptions(
        derivationMethod: kdf_types.DerivationMethod.hdWallet,
        allowWeakPassword: true,
      );
      observe(_KdfStartupPhase.authenticatingWallet);
      var useCanonicalWallet = false;
      try {
        await _openSwapWallet(
          sdk: sdk,
          walletName: walletName,
          walletPassword: walletPassword,
          options: options,
          seedForRegistration: recoveredPasswordKey == null ? seed : null,
          onRegister: () => observe(_KdfStartupPhase.registeringWallet),
        );
      } catch (error) {
        if (!_looksLikeInvalidBip39Seed(error)) rethrow;
        useCanonicalWallet = true;
      }

      if (!useCanonicalWallet) {
        observe(_KdfStartupPhase.verifyingWalletIdentity);
        switch (await _kdfSeedMatch(
          sdk,
          canonicalSeed: seed,
          originalSeed: originalSeed,
          walletPassword: walletPassword,
        )) {
          case _KdfSeedMatch.canonical:
            break;
          case _KdfSeedMatch.legacyLocalized:
            await sdk.auth.signOut();
            useCanonicalWallet = true;
            break;
          case _KdfSeedMatch.mismatch:
            throw const KdfSwapEngineException(
              'The KDF wallet seed does not match the active Stashi Wallet.',
            );
        }
      }

      if (useCanonicalWallet) {
        // Older builds could register a localized mnemonic before the SDK's
        // English-only BIP39 validation rejected it. Preserve that record and
        // use a stable corrected wallet name for the canonical English seed.
        observe(_KdfStartupPhase.authenticatingWallet);
        await _openSwapWallet(
          sdk: sdk,
          walletName: _canonicalKdfWalletName(walletId),
          walletPassword: walletPassword,
          options: options,
          seedForRegistration: seed,
          onRegister: () => observe(_KdfStartupPhase.registeringWallet),
        );
        observe(_KdfStartupPhase.verifyingWalletIdentity);
        await _assertKdfSeedMatches(sdk, seed, walletPassword);
      }
      if (generation != _lifecycleGeneration) {
        await _signOutAndDispose(sdk);
        return;
      }
      observe(_KdfStartupPhase.verifyingRuntime);
      final verification = _verifySupportedRuntime(
        sdk.client.executeRpc,
        rpcPassword,
      );
      await verification;
      if (generation != _lifecycleGeneration) {
        await _signOutAndDispose(sdk);
        return;
      }
      await saveScanStart();
      if (recoveredPasswordKey != null && generation == _lifecycleGeneration) {
        // Both the stored mnemonic and the engine's network have been
        // verified. Repair only this wallet's secure storage entry.
        await _storage.write(key: recoveredPasswordKey, value: walletPassword);
      }
      if (generation != _lifecycleGeneration) {
        await _signOutAndDispose(sdk);
        return;
      }
      _sdk = sdk;
      _walletId = walletId;
      _rpcPassword = rpcPassword;
      _arrrScan = arrrScan;
      _swapServers = swapServers;
      _networkPolicy = policy;
      _runtimeVerification = verification;
    } catch (error) {
      await _signOutAndDispose(sdk);
      if (error is KdfSwapEngineException ||
          isMacOsKeychainAccessDeclined(error)) {
        rethrow;
      }
      throw KdfSwapEngineException('Failed to start KDF swap engine', error);
    }
  }

  /// The desktop SDK uses a fixed RPC port. Never issue an RPC to find
  /// out whether the listener belongs to us. Give an exiting process a
  /// bounded opportunity to release the port before refusing startup.
  @visibleForTesting
  static Future<void> checkDesktopRpcPort(int port) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final probe = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          port,
        );
        await probe.close();
        return;
      } on SocketException catch (error) {
        if (attempt == 4) {
          throw KdfSwapEngineException(
            'The swap engine cannot use its local port. Close other swap wallets and retry. If it stays busy, restart your computer.'
                .tr,
            error,
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  Future<void> _openSwapWallet({
    required KomodoDefiSdk sdk,
    required String walletName,
    required String walletPassword,
    required kdf_types.AuthOptions options,
    required String? seedForRegistration,
    required VoidCallback onRegister,
  }) async {
    try {
      await sdk.auth.signIn(
        walletName: walletName,
        password: walletPassword,
        options: options,
      );
    } on kdf_types.AuthException catch (error) {
      if (error.type != kdf_types.AuthExceptionType.walletNotFound) rethrow;
      if (seedForRegistration == null) {
        throw const KdfSwapEngineException(
          'The original swap wallet could not be found.',
        );
      }
      onRegister();
      await sdk.auth.register(
        walletName: walletName,
        password: walletPassword,
        options: options,
        mnemonic: kdf_types.Mnemonic.plaintext(seedForRegistration),
      );
    }
  }

  Future<void> _assertKdfSeedMatches(
    KomodoDefiSdk sdk,
    String expectedSeed,
    String walletPassword,
  ) async {
    final mnemonic = await sdk.auth.getMnemonicPlainText(walletPassword);
    if (mnemonic.plaintextMnemonic?.trim() != expectedSeed.trim()) {
      throw const KdfSwapEngineException(
        'The KDF wallet seed does not match the active Stashi Wallet.',
      );
    }
  }

  Future<_KdfSeedMatch> _kdfSeedMatch(
    KomodoDefiSdk sdk, {
    required String canonicalSeed,
    required String originalSeed,
    required String walletPassword,
  }) async {
    final mnemonic = await sdk.auth.getMnemonicPlainText(walletPassword);
    final actualSeed = mnemonic.plaintextMnemonic?.trim();
    if (actualSeed == canonicalSeed.trim()) return _KdfSeedMatch.canonical;
    if (originalSeed.trim() != canonicalSeed.trim() &&
        actualSeed == originalSeed.trim()) {
      return _KdfSeedMatch.legacyLocalized;
    }
    return _KdfSeedMatch.mismatch;
  }

  Stream<kdf_types.ActivationProgress> _activateArrr(
    KomodoDefiSdk sdk,
    int generation,
  ) async* {
    final enabled = await sdk.client.rpc.generalActivation.getEnabledCoins();
    _assertActivationEpoch(sdk, generation);
    if (enabled.result.any((coin) => coin.ticker == supportedBase)) {
      yield kdf_types.ActivationProgress.success();
      return;
    }
    final String paramsPath;
    try {
      final support = await getApplicationSupportDirectory();
      paramsPath = path.join(support.path, 'kdf-sapling-params');
      await installSwapSaplingParameters(directory: paramsPath);
    } catch (_) {
      // File errors can carry paths. Retain only a fixed code in diagnostics.
      const code = 'SaplingParamsUnavailable';
      yield kdf_types.ActivationProgress.error(message: code, errorCode: code);
      return;
    }
    _assertActivationEpoch(sdk, generation);
    final user = await sdk.auth.currentUser;
    _assertActivationEpoch(sdk, generation);
    if (user == null) {
      throw const KdfSwapEngineException(
        'The swap wallet is no longer available.',
      );
    }
    final scan = _arrrScan!;
    final asset = _swapServers!.forActivation(_findAsset(sdk, supportedBase));
    final params = ZhtlcActivationParams.fromConfigJson(asset.protocol.config);
    final mode = params.mode!;
    final rpcData = mode.rpcData!;
    final birthday = scan.requestedHeight;
    final activationParams = params.copyWith(
      zcashParamsPath: paramsPath,
      privKeyPolicy: user.walletId.authOptions.privKeyPolicy,
      mode: ActivationMode(
        rpc: mode.rpc,
        rpcData: ActivationRpcData(
          lightWalletDServers: rpcData.lightWalletDServers,
          electrum: rpcData.electrum,
          syncParams: birthday == null
              ? ZhtlcSyncParams.earliest()
              : ZhtlcSyncParams.height(birthday),
        ),
      ),
    );
    yield* scan.activate((payload) {
      _assertActivationEpoch(sdk, generation);
      if (payload['method'] == 'task::enable_z_coin::status') {
        return readKdfArrrActivationStatus({
          ...payload,
          'userpass': _requireRpcPass(),
        }, port: _rpcPort);
      }
      return sdk.client.executeRpc(payload);
    }, activationParams.toRpcParams());
  }

  Future<Map<String, dynamic>> _rpc(Map<String, dynamic> payload) async {
    _currentNetworkPolicy().assertSupported();
    _assertNoGleecEndpoint(payload);
    final generation = _lifecycleGeneration;
    final walletId = _walletId;
    final method = payload['method']?.toString() ?? 'KDF RPC';
    final Map<String, dynamic> response;
    try {
      final testRpc = _rpcForTesting;
      if (testRpc != null) {
        response = await testRpc(payload);
      } else {
        final sdk = _requireSdk();
        response = method == 'trade_preimage'
            ? await readKdfFeePreimage(payload, port: _rpcPort)
            : await sdk.client.executeRpc(payload);
      }
    } catch (error) {
      if (method == 'trade_preimage') {
        throw KdfSwapEngineException(
          error is TimeoutException
              ? 'Fee estimates took too long. Try again.'.tr
              : 'Could not read trade fees. Try again.'.tr,
        );
      }
      throw KdfSwapEngineException(
        '$method did not complete. Reconcile the saved operation before retrying.',
        error,
      );
    }
    _currentNetworkPolicy().assertSupported();
    if (generation != _lifecycleGeneration || walletId != _walletId) {
      throw const KdfSwapEngineException(
        'The swap engine changed while the request was running. Reconcile the saved operation before retrying.',
      );
    }
    final responseMap = Map<String, dynamic>.from(response);
    final error =
        responseMap['error'] ??
        responseMap['error_data'] ??
        responseMap['error_type'];
    if (error != null) {
      var details = responseMap;
      // The desktop SDK wraps an HTTP 400 RPC body in `message`. Decode its
      // structured error rather than exposing the raw body or losing the
      // canonical minimum amount behind a generic transport error.
      final body = responseMap['message'];
      if (method == 'trade_preimage' &&
          body is String &&
          body.length <= 131072) {
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map &&
              decoded['error_type'] is String &&
              decoded['error_data'] is Map) {
            details = Map<String, dynamic>.from(decoded);
          }
        } on FormatException {
          // A non-JSON response remains the generic RPC failure below.
        }
      }
      final kind = details['error_type'];
      final data = details['error_data'];
      if (method == 'trade_preimage' && data is Map) {
        final threshold = kdfDecimal(data['threshold']);
        final ticker = data['coin']?.toString();
        if (kind == 'VolumeTooLow' &&
            threshold != null &&
            threshold > Decimal.zero &&
            SwapAsset.values.any((asset) => asset.ticker == ticker)) {
          throw KdfSwapEngineException(
            'This trade is too small. Increase the $ticker amount to at least $threshold.',
            details,
          );
        }
        if (kind == 'PriceTooLow' &&
            threshold != null &&
            threshold > Decimal.zero) {
          throw KdfSwapEngineException(
            'The limit price must be at least $threshold.',
            details,
          );
        }
      }
      throw KdfSwapEngineException('$method failed', responseMap);
    }
    return responseMap;
  }

  void _assertWalletEpoch(KomodoDefiSdk sdk, int generation) {
    _currentNetworkPolicy().assertSupported();
    if (generation != _lifecycleGeneration || !identical(sdk, _sdk)) {
      throw const KdfSwapEngineException(
        'The swap engine changed while the request was running. Reconcile the saved operation before retrying.',
      );
    }
  }

  kdf_types.Asset _findAsset(KomodoDefiSdk sdk, String ticker) {
    final matches = sdk.assets.findAssetsByConfigId(ticker);
    if (matches.isEmpty) {
      throw KdfSwapEngineException(
        'KDF asset config for $ticker was not found.',
      );
    }
    return matches.first;
  }

  KomodoDefiSdk _requireSdk() {
    final sdk = _sdk;
    if (sdk == null) {
      throw const KdfSwapEngineException('KDF swap engine is not running.');
    }
    return sdk;
  }

  String _requireRpcPass() {
    if (_rpcForTesting != null) return 'test-only-rpc';
    final pass = _rpcPassword;
    if (pass == null || pass.isEmpty) {
      throw const KdfSwapEngineException(
        'KDF RPC password is not initialized.',
      );
    }
    return pass;
  }

  KdfSwapNetworkPolicy _currentNetworkPolicy() {
    _assertShutdownVerified();
    if (transportChangeBarrier.isChanging) {
      return const KdfSwapNetworkPolicy.blocked(
        'changing',
        'Swaps are paused while the network connection changes.',
      );
    }
    return _networkPolicyReader?.call() ?? const KdfSwapNetworkPolicy.direct();
  }

  bool _sameNetworkPolicy(KdfSwapNetworkPolicy? a, KdfSwapNetworkPolicy b) {
    return a != null && a.name == b.name && a.isSupported == b.isSupported;
  }

  Decimal _divide(Decimal a, Decimal b, {required int scale}) {
    return (a / b).toDecimal(scaleOnInfinitePrecision: scale);
  }

  // KDF's canonical MmNumber accepts a fraction. Rounding a reciprocal down
  // could post a buy above the user's maximum price.
  Map<String, String> _inversePrice(Decimal price) {
    return _fractionPrice(Decimal.one, price);
  }

  Map<String, String> _fractionPrice(Decimal numerator, Decimal denominator) {
    final ratio = numerator / denominator;
    return {
      'numer': ratio.numerator.toString(),
      'denom': ratio.denominator.toString(),
    };
  }

  String _uuidFromResponse(Map<String, dynamic> response, String noun) {
    final result = Map<String, dynamic>.from(
      response['result'] as Map? ?? const {},
    );
    final uuid = result['uuid']?.toString();
    if (uuid == null || uuid.isEmpty) {
      throw KdfSwapEngineException(
        'KDF did not return a $noun UUID.',
        response,
      );
    }
    return uuid;
  }

  bool _looksLikeInvalidBip39Seed(Object error) {
    return error.toString().toLowerCase().contains('bip39');
  }

  String _kdfWalletName(String walletId) {
    final digest = sha256.convert(utf8.encode(walletId)).toString();
    return 'pirate_swap_${digest.substring(0, 24)}';
  }

  String _canonicalKdfWalletName(String walletId) {
    return '${_kdfWalletName(walletId)}_bip39';
  }

  String _randomSecret(int length) {
    final random = Random.secure();
    final bytes = List<int>.generate(length, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  void _assertNoGleecEndpoint(Object? value) {
    if (value is String && value.toLowerCase().contains('gleec')) {
      throw const KdfSwapEngineException(
        'Refusing to use Gleec swap endpoint/config.',
      );
    }
    if (value is Map) {
      for (final entry in value.entries) {
        _assertNoGleecEndpoint(entry.key);
        _assertNoGleecEndpoint(entry.value);
      }
    } else if (value is Iterable) {
      value.forEach(_assertNoGleecEndpoint);
    }
  }
}
