import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ffi/generated/models.dart' show WalletMeta;
import 'kdf_network.dart';
import 'kdf_orderbook_parser.dart';
import 'kdf_reloaded_arrr_scan.dart';
import 'swap_models.dart';

export 'kdf_network.dart' show kdfReloadedNetId;

class KdfReloadedException implements Exception {
  const KdfReloadedException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The preview only reads public market data. RPCs for keys, deposits, order
/// submission and transaction broadcasts are deliberately absent.
class KdfReloadedRpc {
  KdfReloadedRpc({required int port, required this._password})
    : _endpoint = Uri.http('127.0.0.1:$port', '/');

  final Uri _endpoint;
  final String _password;
  final _clients = <HttpClient>{};
  bool _closed = false;

  Future<void> verifySession() async {
    // This RPC requires the random password of the process we just launched.
    // The public order book alone cannot verify ownership.
    final result = await _authenticated('get_public_key_hash', const {});
    if (result is! Map || result['public_key_hash'] is! String) {
      throw const KdfReloadedException(
        'Could not verify the local KDF session.',
      );
    }
  }

  Future<KdfOrderbook> loadOrderbook(SwapPair pair) async {
    // The HTTP server can be ready before libp2p finishes dialing. Give the
    // relay time to connect before requesting the pair's first snapshot.
    final clock = Stopwatch()..start();
    while (!await _hasPeers()) {
      if (clock.elapsed >= const Duration(seconds: 8)) {
        throw const KdfReloadedException('Waiting for a KDF Reloaded peer.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    // The first request subscribes to the pair. A relay can deliver its orders
    // just after that request returns an empty book.
    const attempts = 4;
    const retryDelay = Duration(milliseconds: 1500);
    final deadline = clock.elapsed + kdfOrderbookResponseTimeout;
    for (var attempt = 1; ; attempt += 1) {
      final book = await _readOrderbook(
        pair,
        timeout: deadline - clock.elapsed,
      );
      if (!book.isEmpty) return book;
      if (!await _hasPeers()) {
        throw const KdfReloadedException('Waiting for a KDF Reloaded peer.');
      }
      if (attempt == attempts || deadline - clock.elapsed <= retryDelay) {
        return book;
      }
      await Future<void>.delayed(retryDelay);
    }
  }

  Future<bool> _hasPeers() async {
    final peers = (await _request({
      'method': 'get_directly_connected_peers',
      'userpass': _password,
    }))['result'];
    if (peers is! Map) {
      throw const KdfReloadedException('KDF returned an invalid peer list.');
    }
    return peers.isNotEmpty;
  }

  Future<KdfOrderbook> _readOrderbook(
    SwapPair pair, {
    required Duration timeout,
  }) async {
    final response = await _request({
      'method': 'orderbook',
      'base': pair.baseTicker,
      'rel': pair.relTicker,
    }, timeout: timeout);
    if (response['base'] != pair.baseTicker ||
        response['rel'] != pair.relTicker ||
        response['netid'] != kdfReloadedNetId ||
        response['asks'] is! List ||
        response['bids'] is! List) {
      throw const KdfReloadedException('KDF returned an invalid order book.');
    }
    return parseKdfOrderbook(response);
  }

  /// Run a Sapling activation on a disposable engine during integration tests.
  /// The preview UI only calls [loadOrderbook].
  Future<int> scanArrr({
    required WalletMeta wallet,
    int? previousStartHeight,
    required Iterable<Uri> lightwalletdServers,
    required String provingParamsDirectory,
    required Duration timeout,
  }) async {
    final scan = KdfReloadedArrrScan.forWallet(
      wallet,
      previousStartHeight: previousStartHeight,
    );
    final parameters = scan.activationParams(
      lightwalletdServers: lightwalletdServers,
      provingParamsDirectory: provingParamsDirectory,
    );
    final updates = StreamIterator(
      scan.activate(
        (request) => _request({...request, 'userpass': _password}),
        parameters['activation_params']! as Map<String, dynamic>,
      ),
    );
    final clock = Stopwatch()..start();
    try {
      while (await updates.moveNext().timeout(timeout - clock.elapsed)) {
        final progress = updates.current;
        if (progress.isSuccess) return scan.firstBlockHeight;
        if (progress.isError) break;
      }
      throw const KdfReloadedException('KDF could not complete the ARRR scan.');
    } on TimeoutException {
      throw const KdfReloadedException('The ARRR scan did not finish in time.');
    } finally {
      // The test owns the whole process and closes it in its teardown.
      await updates.cancel();
    }
  }

  Future<Object?> _authenticated(
    String method,
    Map<String, Object> params,
  ) async {
    final response = await _request({
      'mmrpc': '2.0',
      'method': method,
      'userpass': _password,
      'params': params,
    });
    return response['result'];
  }

  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (_closed) {
      throw const KdfReloadedException('The KDF session has ended.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2)
      ..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    try {
      return await _post(client, payload).timeout(timeout);
    } on KdfReloadedException {
      rethrow;
    } catch (_) {
      // Transport and decoding errors may contain RPC data. Keep them local.
      throw const KdfReloadedException(
        'Could not read from local KDF Reloaded.',
      );
    } finally {
      _clients.remove(client);
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _post(
    HttpClient client,
    Map<String, dynamic> payload,
  ) async {
    final request = await client.postUrl(_endpoint);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(payload));
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw const KdfReloadedException('Local KDF rejected the request.');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 8 * 1024 * 1024) {
        throw const KdfReloadedException(
          'The local KDF response is too large.',
        );
      }
      bytes.addAll(chunk);
    }
    final result = jsonDecode(utf8.decode(bytes));
    if (result is! Map<String, dynamic> ||
        result['error'] != null ||
        result['error_type'] != null) {
      throw const KdfReloadedException(
        'Local KDF could not complete the request.',
      );
    }
    return result;
  }

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close(force: true);
    }
  }
}
