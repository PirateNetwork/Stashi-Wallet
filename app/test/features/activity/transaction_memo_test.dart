import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';

class _Wallet extends ActiveWalletNotifier {
  @override
  String? build() => 'a';
  void switchWallet() => state = 'b';
}

class _Unlocked extends AppUnlockedNotifier {
  @override
  bool build() => true;
}

TxInfo tx(String id, {int? height = 42, String? memo, int amount = 100}) =>
    TxInfo(
      txid: id,
      height: height,
      timestamp: 1710000000,
      amount: amount,
      fee: BigInt.zero,
      confirmed: height != null,
      expired: false,
      memo: memo,
    );

void main() {
  late ProviderContainer container;
  late List<String> calls;
  late List<Completer<String?>> results;
  setUp(() {
    calls = [];
    results = [];
    container = ProviderContainer(
      overrides: [
        activeWalletProvider.overrideWith(_Wallet.new),
        appUnlockedProvider.overrideWith(_Unlocked.new),
        memoLoaderProvider.overrideWithValue((wallet, id) {
          calls.add('$wallet/$id');
          final result = Completer<String?>();
          results.add(result);
          return result.future;
        }),
      ],
    );
  });
  tearDown(() => container.dispose());

  test(
    'one result is available while older requests are still pending',
    () async {
      final memos = container.read(transactionMemosProvider.notifier);
      final recent = [tx('1'), tx('1'), tx('2'), tx('3'), tx('4')];
      memos.prefetch('a', recent);
      memos.prefetch('a', recent);
      expect(calls, ['a/1', 'a/2', 'a/3']);
      final details = memos.lookup(recent.first.memoRequest);
      results.first.complete('fixture');
      expect(await details, 'fixture');
      expect(
        recent.first.displayMemo(container.read(transactionMemosProvider)),
        'fixture',
      );
      expect(calls, ['a/1', 'a/2', 'a/3', 'a/4']);
      expect(results[1].isCompleted, isFalse);
    },
  );

  test(
    'absence is reused until confirmation and errors are retryable',
    () async {
      final memos = container.read(transactionMemosProvider.notifier);
      final pending = tx('1', height: null).memoRequest;
      final lookup = memos.lookup(pending);
      results.single.complete(null);
      expect(await lookup, isNull);
      expect(await memos.lookup(pending), isNull);
      final confirmed = tx('1').memoRequest;
      final failed = memos.lookup(confirmed);
      results[1].completeError(StateError('offline'));
      await expectLater(failed, throwsStateError);
      final retry = memos.lookup(confirmed);
      results[2].complete('found');
      expect(await retry, 'found');
    },
  );

  for (final event in ['lock', 'decoy', 'rescan', 'switch']) {
    test('$event drops results and stops queued requests', () async {
      final memos = container.read(transactionMemosProvider.notifier);
      memos.prefetch('a', [for (var i = 0; i < 6; i++) tx(i.toString())]);
      results.first.complete('fixture');
      await container.pump();
      expect(container.read(transactionMemosProvider), isNotEmpty);
      switch (event) {
        case 'lock':
          container.read(appUnlockedProvider.notifier).unlocked = false;
        case 'decoy':
          container.read(decoyModeProvider.notifier).enabled = true;
        case 'rescan':
          container.read(walletRescanGenerationProvider.notifier).started();
        case 'switch':
          (container.read(activeWalletProvider.notifier) as _Wallet)
              .switchWallet();
      }
      expect(container.read(transactionMemosProvider), isEmpty);
      for (final result in results.skip(1)) {
        result.complete('late');
      }
      await container.pump();
      expect(container.read(transactionMemosProvider), isEmpty);
      expect(calls, hasLength(4));
    });
  }
}
