import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirate_wallet/core/security/app_preference_storage.dart';
import 'package:pirate_wallet/core/swaps/swap_models.dart';
import 'package:pirate_wallet/features/swap/widgets/swap_orderbook_preferences.dart';

const _ltcKey = 'ui_swap_price_grouping_v1_arrrLtc';
const _varrrKey = 'ui_swap_price_grouping_v1_arrrVarrr';

void main() {
  test('remembers independent market choices across store instances', () async {
    final storage = _MemoryPreferences();
    final first = SwapOrderbookPreferenceStore(storage: storage);
    await first.write(SwapPair.arrrLtc, Decimal.parse('0.000001'));
    await first.write(SwapPair.arrrVarrr, Decimal.parse('0.01'));
    final reopened = SwapOrderbookPreferenceStore(storage: storage);
    expect(await reopened.read(SwapPair.arrrLtc), Decimal.parse('0.000001'));
    expect(await reopened.read(SwapPair.arrrVarrr), Decimal.parse('0.01'));
    expect(storage.values, {_ltcKey: '0.000001', _varrrKey: '0.01'});
  });

  test(
    'invalid persisted values are ignored rather than used as grouping',
    () async {
      final storage = _MemoryPreferences();
      for (final value in [
        'bad',
        '0',
        '-0.001',
        '0.003',
        '0.000000001',
        '1000000000',
      ]) {
        storage.values[_ltcKey] = value;
        final store = SwapOrderbookPreferenceStore(storage: storage);
        expect(await store.read(SwapPair.arrrLtc), isNull, reason: value);
      }
      storage.values.clear();
      expect(
        await SwapOrderbookPreferenceStore(storage: storage)
            .read(SwapPair.arrrLtc),
        isNull,
      );
    },
  );

  test(
    'rejects an unsupported write without changing the selected value',
    () async {
      final storage = _MemoryPreferences();
      final store = SwapOrderbookPreferenceStore(storage: storage);
      await store.write(SwapPair.arrrLtc, Decimal.parse('0.001'));
      expect(
        () => store.write(SwapPair.arrrLtc, Decimal.parse('0.003')),
        throwsArgumentError,
      );
      expect(await store.read(SwapPair.arrrLtc), Decimal.parse('0.001'));
      expect(storage.values[_ltcKey], '0.001');
    },
  );

  test('a delayed initial read cannot replace a newer selection', () async {
    final pending = Completer<String?>();
    final storage = _MemoryPreferences()..readResult = pending.future;
    final store = SwapOrderbookPreferenceStore(storage: storage);
    final read = store.read(SwapPair.arrrLtc);
    await store.write(SwapPair.arrrLtc, Decimal.parse('0.0001'));
    pending.complete('0.001');
    expect(await read, Decimal.parse('0.0001'));
    expect(await store.read(SwapPair.arrrLtc), Decimal.parse('0.0001'));
  });

  test('a late read failure does not hide a newer selection', () async {
    final pending = Completer<String?>();
    final storage = _MemoryPreferences()..readResult = pending.future;
    final store = SwapOrderbookPreferenceStore(storage: storage);
    final read = store.read(SwapPair.arrrLtc);
    await store.write(SwapPair.arrrLtc, Decimal.parse('0.0001'));
    pending.completeError(StateError('preference unavailable'));
    expect(await read, Decimal.parse('0.0001'));
  });

  test(
    'quick selections save in order and reads immediately use the latest',
    () async {
      final firstSave = Completer<void>();
      final storage = _MemoryPreferences()
        ..beforeWrite = (key, value) =>
            value == '0.001' ? firstSave.future : Future<void>.value();
      final store = SwapOrderbookPreferenceStore(storage: storage);
      final first = store.write(SwapPair.arrrLtc, Decimal.parse('0.001'));
      final second = store.write(SwapPair.arrrLtc, Decimal.parse('0.0001'));
      await Future<void>.delayed(Duration.zero);
      expect(storage.started, [(_ltcKey, '0.001')]);
      expect(await store.read(SwapPair.arrrLtc), Decimal.parse('0.0001'));
      firstSave.complete();
      await Future.wait([first, second]);
      expect(storage.started, [(_ltcKey, '0.001'), (_ltcKey, '0.0001')]);
      expect(storage.values[_ltcKey], '0.0001');
    },
  );

  test(
    'a failed save does not block the next selection or another market',
    () async {
      final storage = _MemoryPreferences()
        ..beforeWrite = (key, value) async {
          if (key == _ltcKey && value == '0.001') {
            throw StateError('save failed');
          }
        };
      final store = SwapOrderbookPreferenceStore(storage: storage);
      final failed = store.write(SwapPair.arrrLtc, Decimal.parse('0.001'));
      final expectation = expectLater(failed, throwsStateError);
      final next = store.write(SwapPair.arrrLtc, Decimal.parse('0.0001'));
      final other = store.write(SwapPair.arrrVarrr, Decimal.parse('0.01'));
      await Future.wait([expectation, next, other]);
      expect(storage.values[_ltcKey], '0.0001');
      expect(storage.values[_varrrKey], '0.01');
    },
  );
}

class _MemoryPreferences extends AppPreferenceStorage {
  final values = <String, String>{};
  final started = <(String, String)>[];
  Future<String?>? readResult;
  Future<void> Function(String key, String value)? beforeWrite;

  @override
  Future<String?> read({required String key}) async =>
      readResult == null ? values[key] : await readResult;

  @override
  Future<void> write({required String key, required String value}) async {
    started.add((key, value));
    await beforeWrite?.call(key, value);
    values[key] = value;
  }
}
