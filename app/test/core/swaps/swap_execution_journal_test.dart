import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:pirate_wallet/core/swaps/swap_execution_journal.dart';
import 'package:pirate_wallet/core/swaps/swap_intent_store.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:test/test.dart';

SwapIntent _intent(String id, {String wallet = 'wallet-a'}) {
  final zero = Decimal.zero;
  final now = DateTime.utc(2026, 10, 26);
  return SwapIntent(
    id: id,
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
  );
}

class _FailingStore extends InMemorySwapIntentStore {
  int saves = 0;
  int? failAt;

  @override
  Future<void> save(String walletId, List<SwapIntent> intents) async {
    saves++;
    if (saves == failAt) throw StateError('Fixture storage is unavailable');
    await super.save(walletId, intents);
  }
}

class _SlowStore extends InMemorySwapIntentStore {
  @override
  Future<List<SwapIntent>> load(String walletId) async {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    return super.load(walletId);
  }
}

void main() {
  test('signed transaction is durably recorded before any broadcast', () async {
    final store = InMemorySwapIntentStore();
    final intent = _intent('before-send');
    await store.upsert(intent);
    final journal = SwapExecutionJournal(store);
    var broadcasts = 0;
    final result = await journal.send(
      intent: intent,
      action: 'payout',
      prepare: () async => {
        'txHash': 'stable-hash',
        'txHex': 'fixture-signed-bytes',
      },
      alreadyBroadcast: (_) async => false,
      broadcast: (record) async {
        final durable = await store.find(intent.walletId, intent.id);
        final saved = durable!.journal['payout'] as Map;
        expect(saved['txHash'], 'stable-hash');
        expect(saved['txHex'], 'fixture-signed-bytes');
        expect(saved['broadcast'], isFalse);
        broadcasts++;
        return 'stable-hash';
      },
    );
    expect(broadcasts, 1);
    expect(result['broadcast'], isTrue);
    expect(
      (await store.find(intent.walletId, intent.id))!.journal['payout'],
      result,
    );
  });

  test(
    'lost acknowledgement reconciles the saved transaction after restart',
    () async {
      final store = InMemorySwapIntentStore();
      final intent = _intent('lost-ack');
      await store.upsert(intent);
      var preparations = 0;
      var broadcasts = 0;
      var seenOnNetwork = false;
      Future<Map<String, dynamic>> prepare() async {
        preparations++;
        return {'txHash': 'same-hash', 'txHex': 'same-signed-bytes'};
      }

      await expectLater(
        SwapExecutionJournal(store).send(
          intent: intent,
          action: 'fee',
          prepare: prepare,
          alreadyBroadcast: (_) async => seenOnNetwork,
          broadcast: (_) async {
            broadcasts++;
            seenOnNetwork = true;
            throw StateError(
              'Connection lost after the node accepted the transaction',
            );
          },
        ),
        throwsStateError,
      );
      final result = await SwapExecutionJournal(store).send(
        intent: intent,
        action: 'fee',
        prepare: prepare,
        alreadyBroadcast: (_) async => seenOnNetwork,
        broadcast: (_) async {
          broadcasts++;
          return 'same-hash';
        },
      );
      expect(preparations, 1);
      expect(broadcasts, 1);
      expect(result['broadcast'], isTrue);
    },
  );

  test(
    'unknown broadcast outcome reuses exact bytes rather than paying again',
    () async {
      final store = InMemorySwapIntentStore();
      final intent = _intent('unknown-ack');
      await store.upsert(intent);
      var preparations = 0;
      final attempts = <String>[];
      Future<Map<String, dynamic>> prepare() async {
        preparations++;
        return {'txHash': 'fixed-hash', 'txHex': 'fixed-signed-bytes'};
      }

      await expectLater(
        SwapExecutionJournal(store).send(
          intent: intent,
          action: 'payout',
          prepare: prepare,
          alreadyBroadcast: (_) async => false,
          broadcast: (record) async {
            attempts.add(record['txHex'] as String);
            throw StateError('No acknowledgement');
          },
        ),
        throwsStateError,
      );
      await SwapExecutionJournal(store).send(
        intent: intent,
        action: 'payout',
        prepare: prepare,
        alreadyBroadcast: (_) async => false,
        broadcast: (record) async {
          attempts.add(record['txHex'] as String);
          return 'fixed-hash';
        },
      );
      expect(preparations, 1);
      expect(attempts, ['fixed-signed-bytes', 'fixed-signed-bytes']);
    },
  );

  test('failed signed-transaction persistence prevents broadcast', () async {
    final store = _FailingStore();
    final intent = _intent('storage-fails');
    await store.upsert(intent);
    store.failAt = store.saves + 1;
    var broadcasts = 0;
    await expectLater(
      SwapExecutionJournal(store).send(
        intent: intent,
        action: 'fee',
        prepare: () async => {'txHash': 'hash', 'txHex': 'bytes'},
        alreadyBroadcast: (_) async => false,
        broadcast: (_) async {
          broadcasts++;
          return 'hash';
        },
      ),
      throwsStateError,
    );
    expect(broadcasts, 0);
    expect((await store.find(intent.walletId, intent.id))!.journal, isEmpty);
  });

  test(
    'a failed acknowledgement write preserves the original prepared bytes',
    () async {
      final store = _FailingStore();
      final intent = _intent('ack-write-fails');
      await store.upsert(intent);
      store.failAt = store.saves + 2;
      var preparations = 0;
      var broadcasts = 0;
      await expectLater(
        SwapExecutionJournal(store).send(
          intent: intent,
          action: 'payout',
          prepare: () async {
            preparations++;
            return {'txHash': 'stable', 'txHex': 'original-bytes'};
          },
          alreadyBroadcast: (_) async => false,
          broadcast: (_) async {
            broadcasts++;
            return 'stable';
          },
        ),
        throwsStateError,
      );
      final result = await SwapExecutionJournal(store).send(
        intent: intent,
        action: 'payout',
        prepare: () async {
          preparations++;
          throw StateError('Must not prepare twice');
        },
        alreadyBroadcast: (_) async => true,
        broadcast: (_) async {
          broadcasts++;
          return 'stable';
        },
      );
      expect(preparations, 1);
      expect(broadcasts, 1);
      expect(result['txHex'], 'original-bytes');
      expect(result['broadcast'], isTrue);
    },
  );

  test(
    'an unexpected broadcast hash never becomes a successful receipt',
    () async {
      final store = InMemorySwapIntentStore();
      final intent = _intent('wrong-hash');
      await store.upsert(intent);
      await expectLater(
        SwapExecutionJournal(store).send(
          intent: intent,
          action: 'payout',
          prepare: () async => {'txHash': 'expected', 'txHex': 'bytes'},
          alreadyBroadcast: (_) async => false,
          broadcast: (_) async => 'different',
        ),
        throwsStateError,
      );
      final saved =
          (await store.find(intent.walletId, intent.id))!.journal['payout']
              as Map;
      expect(saved['broadcast'], isFalse);
      expect(saved['txHash'], 'expected');
    },
  );

  test(
    'duplicate jobs share one execution and wallets serialize their actions',
    () async {
      final jobs = SwapJobQueue();
      final release = Completer<void>();
      final entered = Completer<void>();
      final events = <String>[];
      final first = jobs.run('wallet-a', 'same-action', () async {
        events.add('first-start');
        entered.complete();
        await release.future;
        events.add('first-end');
      });
      final duplicate = jobs.run('wallet-a', 'same-action', () async {
        events.add('duplicate-should-not-run');
      });
      final next = jobs.run('wallet-a', 'different-action', () async {
        events.add('next');
      });
      await entered.future;
      expect(identical(first, duplicate), isTrue);
      expect(events, ['first-start']);
      release.complete();
      await Future.wait([first, duplicate, next]);
      expect(events, ['first-start', 'first-end', 'next']);
    },
  );

  test('a failed job does not block subsequent recovery work', () async {
    final jobs = SwapJobQueue();
    final failed = jobs.run('wallet-a', 'fails', () async {
      throw StateError('fixture');
    });
    var recovered = false;
    final recovery = jobs.run('wallet-a', 'recovery', () async {
      recovered = true;
    });
    await expectLater(failed, throwsStateError);
    await recovery;
    expect(recovered, isTrue);
  });

  test('concurrent intent inserts and checkpoint updates do not overwrite each other', () async {
    final store = _SlowStore();
    await Future.wait(
      List.generate(20, (i) => store.upsert(_intent('intent-$i'))),
    );
    expect(await store.load('wallet-a'), hasLength(20));
    await Future.wait(
      List.generate(
        20,
        (i) => store.update(
          'wallet-a',
          'intent-0',
          (current) => current.copyWith(
            journal: {...current.journal, 'checkpoint-$i': true},
          ),
        ),
      ),
    );
    expect((await store.find('wallet-a', 'intent-0'))!.journal, hasLength(20));
    expect(await store.load('wallet-a'), hasLength(20));
    expect(await store.load('wallet-b'), isEmpty);
  });
}
