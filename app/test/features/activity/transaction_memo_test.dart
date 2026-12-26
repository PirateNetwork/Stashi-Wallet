import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pirate_wallet/core/ffi/generated/models.dart';
import 'package:pirate_wallet/core/providers/wallet_providers.dart';
import 'package:pirate_wallet/design/theme.dart';
import 'package:pirate_wallet/features/activity/payment_disclosures_provider.dart';
import 'package:pirate_wallet/features/activity/transaction_detail_screen.dart';
import 'package:pirate_wallet/ui/organisms/p_skeleton.dart';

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
  late List<PaymentDisclosure> proofs;
  late int proofRequests;
  setUp(() {
    proofs = [];
    proofRequests = 0;
    calls = [];
    results = [];
    container = ProviderContainer(
      overrides: [
        activeWalletProvider.overrideWith(_Wallet.new),
        appUnlockedProvider.overrideWith(_Unlocked.new),
        syncProgressStreamProvider.overrideWith((ref) => Stream.value(null)),
        syncStatusProvider.overrideWith((ref) async => null),
        paymentDisclosuresProvider.overrideWith((ref, request) async {
          proofRequests++;
          return proofs;
        }),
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

  testWidgets(
    'a routed transaction shows its prefetched memo on the first frame',
    (tester) async {
      final transaction = tx('1');
      final memos = container.read(transactionMemosProvider.notifier);
      final lookup = memos.lookup(transaction.memoRequest);
      results.single.complete('fixture');
      await lookup;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: PTheme.dark(),
            home: TransactionDetailScreen(
              txid: transaction.txid,
              transaction: transaction,
            ),
          ),
        ),
      );
      expect(find.text('fixture'), findsOneWidget);
      expect(find.byType(PSkeleton), findsNothing);
      expect(calls, hasLength(1));
      (container.read(activeWalletProvider.notifier) as _Wallet).switchWallet();
      await tester.pump();
      expect(find.text('fixture'), findsNothing);
      expect(find.text(transaction.txid), findsNothing);
      expect(calls, hasLength(1));
    },
  );

  testWidgets('a failed memo lookup can be retried from details', (
    tester,
  ) async {
    final transaction = tx('cold');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: PTheme.dark(),
          home: TransactionDetailScreen(
            txid: transaction.txid,
            transaction: transaction,
          ),
        ),
      ),
    );
    expect(calls, ['a/cold']);
    results.single.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Retry'));
    await tester.pump();
    results.last.complete('recovered');
    await tester.pumpAndSettle();
    expect(find.text('recovered'), findsOneWidget);
    expect(calls, ['a/cold', 'a/cold']);
  });

  PaymentDisclosure output(
    int index,
    DepositAddressScope? scope, {
    int value = 42,
  }) => PaymentDisclosure(
    disclosureType: index == 0 ? 'sapling' : 'ironwood',
    txid: 'sent',
    walletScope: scope,
    outputIndex: index,
    address: 'address-$index',
    amount: BigInt.from(value),
    disclosure: 'proof-$index',
  );

  Future<void> requestProof(WidgetTester tester, TxInfo transaction) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: PTheme.dark(),
          home: TransactionDetailScreen(
            txid: transaction.txid,
            transaction: transaction,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final action = find.text('Payment proof');
    await tester.scrollUntilVisible(
      action,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(proofRequests, 0);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(proofRequests, 1);
  }

  testWidgets('change alone cannot be copied as a recipient proof', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(450, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    proofs = [
      output(4, DepositAddressScope.internal),
      output(0, null, value: 0),
    ];
    final transaction = TxInfo(
      txid: 'sent',
      timestamp: 1710000000,
      amount: -100,
      fee: BigInt.from(100),
      netDebit: true,
      feeIsEstimate: true,
      memo: 'fixture',
      confirmed: true,
      expired: false,
    );
    await requestProof(tester, transaction);
    expect(find.text('Sent'), findsOneWidget);
    expect(find.text('Estimated fee'), findsOneWidget);
    expect(find.textContaining('Internal transfer'), findsNothing);
    expect(find.text('Change (returned)'), findsOneWidget);
    expect(find.textContaining('Only change was recovered'), findsOneWidget);
    expect(find.byTooltip('Copy payment proof'), findsNothing);
    expect(find.text('proof-4'), findsNothing);
    expect(find.text('proof-0'), findsNothing);
  });

  testWidgets('owned Sapling payment and Ironwood change remain distinct', (
    tester,
  ) async {
    proofs = [
      output(0, DepositAddressScope.external_),
      output(4, DepositAddressScope.internal),
    ];
    await requestProof(tester, tx('sent', amount: -100, memo: 'fixture'));
    expect(find.text('Your receiving address'), findsOneWidget);
    expect(find.text('address-0'), findsOneWidget);
    expect(find.text('proof-0'), findsOneWidget);
    expect(find.text('Change (returned)'), findsOneWidget);
    expect(find.byTooltip('Copy payment proof'), findsOneWidget);
    expect(find.text('proof-4'), findsNothing);
  });

  testWidgets('a single recipient is visible without inferring ownership', (
    tester,
  ) async {
    proofs = [output(0, null)];
    await requestProof(tester, tx('sent', amount: -100, memo: 'fixture'));
    expect(find.text('Recipient'), findsOneWidget);
    expect(find.text('address-0'), findsOneWidget);
    expect(find.text('Your receiving address'), findsNothing);
  });

  testWidgets('payment proof recovery requires an explicit request', (
    tester,
  ) async {
    await requestProof(tester, tx('sent', amount: -100, memo: 'fixture'));
    expect(find.text('Payment proof unavailable'), findsOneWidget);
    expect(calls, isEmpty);
  });
}
