import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:komodo_defi_framework/komodo_defi_framework.dart';
import 'package:pirate_wallet/core/swaps/kdf_seed_nodes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SDK bootstrap and preview see the same bundled 8762 relays', () async {
    final hosts = await loadKdfSeedHosts();
    expect(hosts, [
      'seed01.netid8762.fans',
      'seed02.netid8762.fans',
      'seed02.swapscope.net',
      'mm2seed.shorelinecrypto.com',
      'peer1.rincoin.online',
    ]);

    final registry = await withKdfSeedRegistry(SeedNodeService.fetchSeedNodes);
    expect(registry.netId, 8762);
    expect(registry.seedNodes, hosts);

    for (final url in [
      'https://kmdclassic.github.io/coins/seed-nodes.json',
      'https://raw.githubusercontent.com/kmdclassic/coins/master/seed-nodes.json',
    ]) {
      final response = await withKdfSeedRegistry(
        () => http.get(Uri.parse(url)),
      );
      expect(response.statusCode, 200);
      for (final host in hosts) {
        expect(response.body, contains(host));
      }
    }
  });
}
