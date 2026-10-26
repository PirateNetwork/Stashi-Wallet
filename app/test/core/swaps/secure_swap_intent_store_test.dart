import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/swaps/secure_swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';

SwapIntent _intent(String wallet) {
  final zero = Decimal.zero;
  final now = DateTime.utc(2026, 10, 26);
  return SwapIntent(
    id: 'stored',
    walletId: wallet,
    side: SwapSide.buyArrr,
    status: SwapIntentStatus.settling,
    createdAt: now,
    updatedAt: now,
    plan: SwapPlan(
      side: SwapSide.buyArrr,
      referencePriceLtcPerArrr: zero,
      marketArrrAmount: zero,
      marketLtcAmount: zero,
      remainderLtcAmount: zero,
      remainderArrrAmount: zero,
      slippageCap: zero,
      realizedSlippage: zero,
      fills: const [],
      appFeeArrrAmount: zero,
    ),
    journal: const {
      'payout': {
        'txHash': 'signed-tx-id',
        'txHex': 'signed-bytes',
        'broadcast': false,
      },
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'restarted store retains signed checkpoints and wallet isolation',
    () async {
      await SecureStorageSwapIntentStore(storage: storage)
          .upsert(_intent('wallet-a'));
      final restarted = SecureStorageSwapIntentStore(storage: storage);
      final restored = await restarted.find('wallet-a', 'stored');
      expect(restored, isNotNull);
      expect(restored!.journal, _intent('wallet-a').journal);
      expect(await restarted.load('wallet-b'), isEmpty);
      expect(restored.executionVersion, 2);
    },
  );

  for (final corrupt in ['', '  ', '{broken', '{}', '[{}]', '[1]']) {
    test(
      'unreadable recovery data is preserved instead of overwritten: $corrupt',
      () async {
        const key = 'pirate_swap_intents_v1.wallet-a';
        FlutterSecureStorage.setMockInitialValues({key: corrupt});
        final store = SecureStorageSwapIntentStore(storage: storage);
        await expectLater(store.load('wallet-a'), throwsStateError);
        await expectLater(store.upsert(_intent('wallet-a')), throwsStateError);
        await expectLater(
          store.save('wallet-a', [_intent('wallet-a')]),
          throwsStateError,
        );
        expect(await storage.read(key: key), corrupt);
      },
    );
  }

  test(
    'legacy records keep their version and original recovery data',
    () async {
      final legacy = _intent('wallet-a').toJson()..remove('executionVersion');
      final plan = legacy['plan'] as Map<String, dynamic>;
      plan.remove('accountingVersion');
      FlutterSecureStorage.setMockInitialValues({
        'pirate_swap_intents_v1.wallet-a': jsonEncode([legacy]),
      });
      final restored = (await SecureStorageSwapIntentStore(
        storage: storage,
      ).load('wallet-a')).single;
      expect(restored.executionVersion, 1);
      expect(restored.plan.accountingVersion, 1);
      expect(restored.journal['payout'], _intent('wallet-a').journal['payout']);
    },
  );

  test('a stored record cannot belong to another wallet', () async {
    const key = 'pirate_swap_intents_v1.wallet-a';
    final original = jsonEncode([_intent('wallet-b').toJson()]);
    FlutterSecureStorage.setMockInitialValues({key: original});
    final store = SecureStorageSwapIntentStore(storage: storage);
    await expectLater(store.load('wallet-a'), throwsStateError);
    await expectLater(store.upsert(_intent('wallet-a')), throwsStateError);
    expect(await storage.read(key: key), original);
  });

  test(
    'saving a different wallet does not overwrite the stored recovery data',
    () async {
      const key = 'pirate_swap_intents_v1.wallet-a';
      final store = SecureStorageSwapIntentStore(storage: storage);
      await store.upsert(_intent('wallet-a'));
      final original = await storage.read(key: key);
      await expectLater(
        store.save('wallet-a', [_intent('wallet-b')]),
        throwsStateError,
      );
      expect(await storage.read(key: key), original);
    },
  );

  test(
    'duplicate intent identities cannot hide an alternate signed receipt',
    () async {
      const key = 'pirate_swap_intents_v1.wallet-a';
      final first = _intent('wallet-a').toJson();
      final second = {
        ...first,
        'journal': {
          'payout': {'txHash': 'different-tx'},
        },
      };
      final original = jsonEncode([first, second]);
      FlutterSecureStorage.setMockInitialValues({key: original});
      final store = SecureStorageSwapIntentStore(storage: storage);
      await expectLater(store.load('wallet-a'), throwsStateError);
      expect(await storage.read(key: key), original);
    },
  );
}
