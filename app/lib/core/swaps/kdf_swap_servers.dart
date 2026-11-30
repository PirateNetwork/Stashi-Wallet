import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:komodo_defi_types/komodo_defi_types.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'swap_models.dart';

const _assetPath = 'assets/swaps/servers-v1.json';
const _maximumListBytes = 8 * 1024;
final _updatesUrl = Uri.parse(
  'https://raw.githubusercontent.com/PirateNetwork/Stashi-Wallet/main/app/$_assetPath',
);

/// Only server addresses are updated. Coin and activation policy come from
/// the bundled SDK asset, including on installs with an old SDK cache.
final class KdfSwapServers {
  const KdfSwapServers._(this._electrum, this._arrrLightwalletd);

  final Map<SwapAsset, List<String>> _electrum;
  final List<String> _arrrLightwalletd;

  factory KdfSwapServers.parse(String source) {
    final config = jsonDecode(source);
    if (config is! Map<String, dynamic> ||
        config.length != SwapAsset.values.length) {
      throw const FormatException('Invalid swap server list.');
    }

    final electrum = <SwapAsset, List<String>>{};
    late final List<String> arrrLightwalletd;
    for (final coin in SwapAsset.values) {
      final entry = config[coin.ticker];
      final isArrr = coin == SwapAsset.arrr;
      if (entry is! Map<String, dynamic> ||
          entry.length != (isArrr ? 2 : 1) ||
          !entry.containsKey('electrum') ||
          (isArrr && !entry.containsKey('light_wallet_d_servers'))) {
        throw const FormatException('Invalid swap coin server list.');
      }
      electrum[coin] = _parseEndpoints(entry['electrum'], _electrumEndpoint);
      if (isArrr) {
        arrrLightwalletd = _parseEndpoints(
          entry['light_wallet_d_servers'],
          _lightwalletdEndpoint,
        );
      }
    }
    return KdfSwapServers._(Map.unmodifiable(electrum), arrrLightwalletd);
  }

  Asset forActivation(Asset bundled) {
    final coin = SwapAsset.parse(bundled.id.id);
    final protocol = ProtocolClass.fromJson({
      ...bundled.protocol.config,
      // The SDK resolves 'servers' before legacy Electrum field names.
      'servers': [
        for (final server in _electrum[coin]!)
          {
            'url': server,
            'protocol': 'SSL',
            'disable_cert_verification': false,
          },
      ],
      if (coin == SwapAsset.arrr) 'light_wallet_d_servers': _arrrLightwalletd,
    }, requestedType: bundled.protocol.subClass);
    return bundled.copyWith(protocol: protocol);
  }
}

List<String> _parseEndpoints(Object? value, String? Function(String) parse) {
  if (value is! List || value.isEmpty || value.length > 16) {
    throw const FormatException('Invalid number of swap servers.');
  }
  final endpoints = <String>{};
  for (final entry in value) {
    final endpoint = entry is String ? parse(entry) : null;
    if (endpoint == null || !endpoints.add(endpoint)) {
      throw const FormatException('Invalid or duplicate swap server address.');
    }
  }
  return List.unmodifiable(endpoints);
}

final _dnsName = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,62}$',
);

bool _isServerAddress(Uri uri) =>
    uri.host.length <= 253 &&
    _dnsName.hasMatch(uri.host) &&
    !const [
      'localhost',
      'local',
      'internal',
      'onion',
      'i2p',
    ].contains(uri.host.split('.').last) &&
    !uri.authority.contains('@') &&
    !uri.hasQuery &&
    !uri.hasFragment;

String? _electrumEndpoint(String input) {
  final uri = Uri.tryParse('tls://$input');
  if (uri == null ||
      !_isServerAddress(uri) ||
      uri.path.isNotEmpty ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return '${uri.host}:${uri.port}';
}

String? _lightwalletdEndpoint(String input) {
  final uri = Uri.tryParse(input);
  if (uri == null ||
      uri.scheme != 'https' ||
      !_isServerAddress(uri) ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return 'https://${uri.host}:${uri.port}';
}

/// Loads a valid server list. A caller can omit the network update by passing
/// a null [download] to use the last valid list or the bundled defaults.
Future<KdfSwapServers> loadKdfSwapServers({
  Future<String> Function()? download = _downloadServerList,
  Future<File?> Function() cacheFile = _serverCacheFile,
  Future<String> Function() loadBundled = _bundledServerList,
}) async {
  final cache = await cacheFile();
  if (download != null) {
    try {
      final text = await download();
      final servers = KdfSwapServers.parse(text);
      if (cache != null) {
        try {
          await _saveServerList(cache, text);
        } on FileSystemException {
          // A valid response is usable even when the cache is unwritable.
        }
      }
      return servers;
    } on IOException {
      // Fall back to the last valid list when the update cannot be downloaded.
    } on HttpException {
      // An unsuccessful response is not a server list.
    } on TimeoutException {
      // The startup deadline expired.
    } on FormatException {
      // Keep the existing cache if the remote document is invalid.
    }
  }
  if (cache != null) {
    try {
      if (await cache.length() <= _maximumListBytes) {
        return KdfSwapServers.parse(await cache.readAsString());
      }
    } on FileSystemException {
      // A first run has no cache.
    } on FormatException {
      // A damaged cache must not prevent swap startup.
    }
  }
  return KdfSwapServers.parse(await loadBundled());
}

Future<File?> _serverCacheFile() async {
  try {
    final directory = await getApplicationSupportDirectory();
    return File(path.join(directory.path, 'swap-servers-v1.json'));
  } on MissingPlatformDirectoryException {
    return null;
  } on PlatformException {
    return null;
  }
}

Future<void> _saveServerList(File cache, String text) async {
  await cache.parent.create(recursive: true);
  final staging = await cache.parent.createTemp('.swap-servers-');
  try {
    final file = File(path.join(staging.path, 'servers.json'));
    await file.writeAsString(text, flush: true);
    await file.rename(cache.path);
  } finally {
    await staging.delete();
  }
}

Future<String> _bundledServerList() => rootBundle.loadString(_assetPath);

Future<String> _downloadServerList() async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    return await _readServerList(client).timeout(const Duration(seconds: 3));
  } finally {
    client.close(force: true);
  }
}

Future<String> _readServerList(HttpClient client) async {
  final request = await client.getUrl(_updatesUrl);
  request.followRedirects = false;
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok ||
      response.contentLength > _maximumListBytes) {
    throw HttpException('Swap server list unavailable.');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _maximumListBytes) {
      throw const FormatException('Swap server list is too large.');
    }
    bytes.add(chunk);
  }
  return utf8.decode(bytes.takeBytes());
}
