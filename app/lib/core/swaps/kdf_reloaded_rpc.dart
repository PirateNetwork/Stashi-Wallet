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
    for (var attempt = 1; ; attempt += 1) {
      final book = await _readOrderbook(pair);
      if (!book.isEmpty) return book;
      if (!await _hasPeers()) {
        throw const KdfReloadedException('Waiting for a KDF Reloaded peer.');
      }
      if (attempt == attempts) return book;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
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

  Future<KdfOrderbook> _readOrderbook(SwapPair pair) async {
    final response = await _request({
      'method': 'orderbook',
      'base': pair.baseTicker,
      'rel': pair.relTicker,
    });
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
    final init = await _authenticated(
      'task::enable_z_coin::init',
      scan.activationParams(
        lightwalletdServers: lightwalletdServers,
        provingParamsDirectory: provingParamsDirectory,
      ),
    );
    final taskId = init is Map ? init['task_id'] : null;
    if (taskId is! int || taskId < 0) {
      throw const KdfReloadedException('KDF did not start the ARRR scan.');
    }
    final clock = Stopwatch()..start();
    while (clock.elapsed < timeout) {
      final progress = await _authenticated('task::enable_z_coin::status', {
        'task_id': taskId,
        'forget_if_finished': true,
      });
      if (progress case {'status': 'Ok', 'details': final details}) {
        return scan.verifyResult(details);
      }
      if (progress is! Map || progress['status'] != 'InProgress') {
        throw const KdfReloadedException(
          'KDF could not complete the ARRR scan.',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    // The test owns the whole process and closes it in its teardown.
    throw const KdfReloadedException('The ARRR scan did not finish in time.');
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

  Future<Map<String, dynamic>> _request(Map<String, Object> payload) async {
    if (_closed) {
      throw const KdfReloadedException('The KDF session has ended.');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2)
      ..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    try {
      return await _post(client, payload).timeout(const Duration(seconds: 8));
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
    Map<String, Object> payload,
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
