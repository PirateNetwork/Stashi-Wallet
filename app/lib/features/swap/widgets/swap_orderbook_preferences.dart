import 'package:decimal/decimal.dart';

import '../../../core/security/app_preference_storage.dart';
import '../../../core/swaps/swap_models.dart';
import 'swap_orderbook_depth.dart';

/// Remembers non-secret display grouping independently for each market.
class SwapOrderbookPreferenceStore {
  SwapOrderbookPreferenceStore({this.storage = appPreferenceStorage});

  final AppPreferenceStorage storage;
  final _selected = <SwapPair, Decimal>{};
  final _revisions = <SwapPair, int>{};
  final _writes = <SwapPair, Future<void>>{};

  String _key(SwapPair pair) => 'ui_swap_price_grouping_v1_${pair.name}';

  Future<Decimal?> read(SwapPair pair) async {
    final selected = _selected[pair];
    if (selected != null) return selected;
    final revision = _revisions[pair] ?? 0;
    String? stored;
    try {
      stored = await storage.read(key: _key(pair));
    } catch (_) {
      // A late read failure must not undo a choice made while it was pending.
      if ((_revisions[pair] ?? 0) != revision) return _selected[pair];
      rethrow;
    }
    if ((_revisions[pair] ?? 0) != revision) return _selected[pair];
    final parsed = stored == null ? null : Decimal.tryParse(stored);
    if (parsed == null || !isSwapOrderbookGroupingStep(parsed)) return null;
    _selected[pair] = parsed;
    return parsed;
  }

  Future<void> write(SwapPair pair, Decimal step) {
    if (!isSwapOrderbookGroupingStep(step)) {
      throw ArgumentError.value(step, 'step', 'Unsupported price grouping');
    }
    _revisions[pair] = (_revisions[pair] ?? 0) + 1;
    _selected[pair] = step;
    // Keep a quick series of selections in order, including after a failed save.
    final write = (_writes[pair] ?? Future<void>.value()).then(
      (_) => storage.write(key: _key(pair), value: step.toString()),
    );
    _writes[pair] = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }
}

final swapOrderbookPreferenceStore = SwapOrderbookPreferenceStore();
