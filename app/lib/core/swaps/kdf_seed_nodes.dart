import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:komodo_defi_types/komodo_defi_type_utils.dart'
    show jsonListFromString;
import 'package:komodo_defi_types/komodo_defi_types.dart' show SeedNode;

import 'kdf_network.dart';

// https://github.com/netid8762/coins/blob/c3bd82b9ceade261c02c7b32afb089ea2531f08f/seed-nodes.json
const _seedRegistryAsset = 'assets/swaps/seed-nodes.json';

const _sdkSeedRegistryUrls = {
  'https://kmdclassic.github.io/coins/seed-nodes.json',
  'https://raw.githubusercontent.com/kmdclassic/coins/master/seed-nodes.json',
};

Future<List<String>> loadKdfSeedHosts() async {
  final registry = await rootBundle.loadString(_seedRegistryAsset);
  final nodes = SeedNode.fromJsonList(jsonListFromString(registry));
  return nodes
      .where((node) => node.netId == kdfReloadedNetId)
      .map((node) => node.host)
      .toSet()
      .toList(growable: false);
}

/// Supplies the bundled registry to the SDK's authenticated and anonymous
/// startup paths. The pinned SDK takes its seeds from an HTTP request and has
/// no seed override in its authentication API.
Future<T> withKdfSeedRegistry<T>(Future<T> Function() action) =>
    http.runWithClient(action, _KdfSeedRegistryClient.new);

class _KdfSeedRegistryClient extends http.BaseClient {
  final _client = IOClient();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET' &&
        _sdkSeedRegistryUrls.contains(request.url.toString())) {
      final json = await rootBundle.loadString(_seedRegistryAsset);
      return http.StreamedResponse(
        Stream.value(utf8.encode(json)),
        200,
        request: request,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }
    return _client.send(request);
  }

  @override
  void close() => _client.close();
}
