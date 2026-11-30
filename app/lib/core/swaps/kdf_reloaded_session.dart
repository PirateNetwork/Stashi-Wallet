import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../ffi/ffi_bridge.dart';
import '../ffi/generated/models.dart' show TunnelMode_Direct;
import '../network/transport_change_barrier.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_reloaded_rpc.dart';
import 'kdf_seed_nodes.dart';
import 'swap_models.dart';

// SHA-256 of the separately distributed upstream v0.5.0-beta.2 executables.
// Commit c1b2834b78ef682808d443168ad46433bac94910.
const _releaseDigests = {
  'windows_x64':
      '925c095ce764dd90088ed564b0fe56c3ad9f0e8a68f4d16e65133b9ed85a4a84',
  'linux_x64':
      '6949af71e54049128be9a036e1432fc581890dd23df59be6c644ab2692fb0699',
  'linux_arm64':
      '6e069f43e7e039f7b0b06e945afc18ef90fb09fd2f29e5e62e6978900cbd5ac1',
  'macos_x64':
      'b7e30faef472d519e11f00c703bbc78d8a42b3fb69cd135f43d1982719a593b2',
  'macos_arm64':
      'b6b408356dce9a0830d73c39b2b450a4afcee736c7d5f135a518f10d61130d3e',
};
const _registryAssets = 'packages/komodo_defi_framework/assets/config';
const _relayTcpPort = 42845; // KDF's TCP port for netid 8762.

/// Owns a short-lived KDF process and never supplies a Stashi wallet identity.
/// Even its local RPC credentials belong to the disposable preview session.
class KdfReloadedSession {
  KdfReloadedSession({
    required this._executable,
    List<String>? relays,
    this._assertNetworkPolicy,
  }) : _relays = relays == null ? null : List.unmodifiable(relays.toSet());

  factory KdfReloadedSession.fromEnvironment({bool enforceTransport = false}) {
    final relays = (Platform.environment['STASHI_KDF_RELOADED_RELAYS'] ?? '')
        .split(',')
        .map((relay) => relay.trim())
        .where((relay) => relay.isNotEmpty)
        .toList();
    return KdfReloadedSession(
      executable: File(
        Platform.environment['STASHI_KDF_RELOADED_EXECUTABLE'] ?? '',
      ),
      relays: relays.isEmpty ? null : relays,
      assertNetworkPolicy: enforceTransport ? _assertDirectTransport : null,
    );
  }

  static Future<void> _assertDirectTransport() async {
    if (transportChangeBarrier.isChanging ||
        await FfiBridge.getTunnel() is! TunnelMode_Direct) {
      throw const KdfReloadedException(
        'KDF Reloaded requires Direct networking.',
      );
    }
  }

  final File _executable;
  final List<String>? _relays;
  final Future<void> Function()? _assertNetworkPolicy;
  Future<KdfReloadedRpc>? _startup;
  Future<void>? _closing;
  Process? _process;
  Directory? _workspace;
  KdfReloadedRpc? _rpc;
  bool _closed = false;

  Future<KdfOrderbook> loadOrderbook(SwapPair pair) async {
    return (await connect()).loadOrderbook(pair);
  }

  Future<KdfReloadedRpc> connect() async {
    _checkOpen();
    final startup = _startup ??= _start();
    final KdfReloadedRpc rpc;
    try {
      rpc = await startup;
    } catch (_) {
      if (identical(startup, _startup)) _startup = null;
      rethrow;
    }
    return rpc;
  }

  Future<KdfReloadedRpc> _start() async {
    try {
      await _assertNetworkPolicy?.call();
      _checkOpen();
      final expected = _releaseDigests[Abi.current().toString()];
      if (expected == null) {
        throw const KdfReloadedException(
          'The KDF beta has no build for this device.',
        );
      }
      if (!_executable.isAbsolute || !_executable.existsSync()) {
        throw const KdfReloadedException(
          'Set the path to the KDF Reloaded beta executable.',
        );
      }
      final digest = await sha256.bind(_executable.openRead()).first;
      if (digest.toString() != expected) {
        throw const KdfReloadedException(
          'This executable does not match the pinned KDF Reloaded release.',
        );
      }
      _checkOpen();
      final relays = _relays ?? await _relayHosts();
      _checkOpen();

      // A fresh directory also prevents Reloaded from opening or resuming any
      // old engine's wallet, open orders or swap journals.
      final workspace = _workspace = await Directory.systemTemp.createTemp(
        'stashi-kdf-beta-',
      );
      final reservation = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      final port = reservation.port;
      await reservation.close();
      final password = _randomRpcPassword();
      final coins = await _coinDefinitions();
      _checkOpen();
      final config = File('${workspace.path}${Platform.pathSeparator}MM2.json');
      await config.writeAsString(
        jsonEncode({
          'rpcip': '127.0.0.1',
          'rpcport': port,
          'rpc_local_only': true,
          'rpc_password': password,
          'rpccors': 'http://127.0.0.1:$port',
          'passphrase': _randomSecret(),
          'dbdir': '${workspace.path}${Platform.pathSeparator}DB',
          'netid': kdfReloadedNetId,
          'seednodes': relays,
          'coins': coins,
        }),
      );
      _checkOpen();
      final process = _process = await Process.start(
        _executable.path,
        const [],
        workingDirectory: workspace.path,
        includeParentEnvironment: false,
        environment: {
          'MM_CONF_PATH': config.path,
          if (Platform.isWindows && Platform.environment['SystemRoot'] != null)
            'SystemRoot': Platform.environment['SystemRoot']!,
        },
      );
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      unawaited(process.stdin.close());
      unawaited(
        process.exitCode.then((_) {
          if (identical(_process, process)) {
            _process = null;
            _rpc?.close();
          }
        }),
      );
      _checkOpen();
      final rpc = _rpc = KdfReloadedRpc(port: port, password: password);
      final clock = Stopwatch()..start();
      while (true) {
        try {
          await rpc.verifySession();
          break;
        } on KdfReloadedException {
          _checkOpen();
          if (_process == null ||
              clock.elapsed >= const Duration(seconds: 20)) {
            throw const KdfReloadedException('KDF Reloaded could not start.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
      // Only the disposable process needs these values, and only at startup.
      await config.delete();
      _checkOpen();
      return rpc;
    } catch (error) {
      await _stop();
      if (error is KdfReloadedException) rethrow;
      throw const KdfReloadedException('Could not open the KDF Reloaded beta.');
    }
  }

  void _checkOpen() {
    if (_closed) {
      throw const KdfReloadedException('The KDF session has ended.');
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    // Cancel outstanding RPCs and stop networking before awaiting startup.
    _rpc?.close();
    _process?.kill(ProcessSignal.sigkill);
    try {
      await _startup;
    } catch (_) {
      // Startup already stopped its own resources.
    }
    await _stop();
  }

  Future<void> _stop() async {
    _rpc?.close();
    final process = _process;
    _process = null;
    if (process != null) {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }
    final workspace = _workspace;
    _workspace = null;
    try {
      await workspace?.delete(recursive: true);
    } on FileSystemException {
      // The directory contains a throwaway identity and public market data.
    }
  }
}

Future<List<Map<String, dynamic>>> _coinDefinitions() async {
  // Use the same coin definitions as the existing integration. Reloaded's
  // order book needs the protocol and address encoding even without activation.
  final encoded = await rootBundle.loadString('$_registryAssets/coins.json');
  final decoded = jsonDecode(encoded) as List;
  const tickers = {'ARRR', 'LTC', 'vARRR'};
  final coins = decoded
      .whereType<Map<String, dynamic>>()
      .where((coin) => tickers.contains(coin['coin']))
      .toList(growable: false);
  if (coins.length != tickers.length) {
    throw const KdfReloadedException(
      'Could not load the swap market definitions.',
    );
  }
  return coins;
}

Future<List<String>> _relayHosts() async {
  final hosts = await loadKdfSeedHosts();
  if (hosts.isEmpty) {
    throw const KdfReloadedException('No netid 8762 relays are configured.');
  }
  // Reloaded initially dials just four random seeds. An outdated registry can
  // leave every slot occupied by an offline server. Prefer hosts accepting TCP
  // now, then let Reloaded negotiate and verify the actual P2P connection.
  final results = await Future.wait(
    hosts.map((host) async {
      try {
        final socket = await Socket.connect(
          host,
          _relayTcpPort,
          timeout: const Duration(seconds: 3),
        );
        socket.destroy();
        return host;
      } on SocketException {
        return null;
      }
    }),
  );
  final reachable = results.nonNulls.toList(growable: false);
  // A slow connection can miss the probe deadline. Give KDF its own chance.
  return reachable.isEmpty ? hosts : reachable;
}

String _randomRpcPassword() {
  // The beta requires at most 32 characters, all four character classes,
  // and rejects three identical consecutive characters.
  final disallowed = RegExp(r'password|(.)\1\1', caseSensitive: false);
  String password;
  do {
    password = 'Aa1!${_randomSecret(21)}';
  } while (disallowed.hasMatch(password));
  return password;
}

String _randomSecret([int bytes = 32]) {
  final random = Random.secure();
  return base64UrlEncode(List.generate(bytes, (_) => random.nextInt(256)));
}
