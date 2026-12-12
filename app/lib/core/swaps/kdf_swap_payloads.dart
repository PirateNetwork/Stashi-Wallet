import 'package:decimal/decimal.dart';

enum KdfTradeMethod {
  buy,
  sell;

  Map<String, Map<String, dynamic>> toJson() => {name: <String, dynamic>{}};
}

class KdfSwapPayloads {
  const KdfSwapPayloads._();

  // Keep the pinned engine's default, explicitly, for tracked taker attempts.
  static const targetedMatchWindow = Duration(seconds: 30);

  static Map<String, dynamic> orderbook({
    required String rpcPass,
    required String base,
    required String rel,
  }) => {
    'method': 'orderbook',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {'base': base, 'rel': rel},
  };

  static Map<String, dynamic> tradePreimage({
    required String rpcPass,
    required String base,
    required String rel,
    required String swapMethod,
    Object? volume,
    Object? price,
    bool? max,
  }) => {
    'method': 'trade_preimage',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {
      'base': base,
      'rel': rel,
      'swap_method': swapMethod,
      'volume': ?volume,
      'price': ?price,
      'max': ?max,
    },
  };

  static Map<String, dynamic> startSwap({
    required String rpcPass,
    required String base,
    required String rel,
    required String baseAmount,
    required String relAmount,
    required String method,
  }) => {
    'method': 'start_swap',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {
      'base': base,
      'rel': rel,
      'base_coin_amount': baseAmount,
      'rel_coin_amount': relAmount,
      'method': KdfTradeMethod.values.byName(method).toJson(),
    },
  };

  static Map<String, dynamic> setOrder({
    required String rpcPass,
    required String base,
    required String rel,
    required Object price,
    required String volume,
    String? minVolume,
  }) => {
    'method': 'setprice',
    'userpass': rpcPass,
    'base': base,
    'rel': rel,
    'price': price,
    'volume': volume,
    'min_volume': ?minVolume,
    // Each durable intent owns its own order; a new order must not silently
    // cancel another intent's maker orders for the same trading pair.
    'cancel_previous': false,
  };

  /// start_swap currently drops order_type when delegating to buy/sell.
  /// Use their supported legacy contract to prevent a Simple swap from
  /// silently becoming an open maker order after its matching timeout.
  static Map<String, dynamic> immediateTrade({
    required String rpcPass,
    required String base,
    required String rel,
    required KdfTradeMethod method,
    required Object volume,
    required Object price,
    String? orderId,
  }) => {
    'method': method.name,
    'userpass': rpcPass,
    'base': base,
    'rel': rel,
    'volume': volume,
    'price': price,
    'order_type': {'type': 'FillOrKill'},
    if (orderId != null) 'timeout': targetedMatchWindow.inSeconds,
    if (orderId != null)
      'match_by': {
        'type': 'Orders',
        'data': [orderId],
      },
  };

  static Map<String, dynamic> cancelOrder({
    required String rpcPass,
    required String uuid,
  }) => {'method': 'cancel_order', 'userpass': rpcPass, 'uuid': uuid};

  static Map<String, dynamic> myOrders({required String rpcPass}) => {
    'method': 'my_orders',
    'userpass': rpcPass,
  };

  static Map<String, dynamic> validateAddress({
    required String rpcPass,
    required String coin,
    required String address,
  }) => {
    'method': 'validateaddress',
    'userpass': rpcPass,
    'coin': coin,
    'address': address,
  };

  static Map<String, dynamic> orderStatus({
    required String rpcPass,
    required String uuid,
  }) => {'method': 'order_status', 'userpass': rpcPass, 'uuid': uuid};

  static Map<String, dynamic> recentSwaps({
    required String rpcPass,
    int limit = 100,
    String? fromUuid,
  }) => {
    'method': 'my_recent_swaps',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {'limit': limit, 'from_uuid': ?fromUuid},
  };

  static Map<String, dynamic> swapStatus({
    required String rpcPass,
    required String uuid,
  }) => {
    'method': 'my_swap_status',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {'uuid': uuid},
  };

  static Map<String, dynamic> recoveryStatus({
    required String rpcPass,
    required String uuid,
    bool preview = false,
  }) => {
    'method': 'my_swap_recovery_status',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {'uuid': uuid, if (preview) 'include_recovery_preview': true},
  };

  // Reloaded registers this method in the legacy dispatcher, with nested
  // parameters. Adding an mmrpc version routes it to a different dispatcher.
  static Map<String, dynamic> recoverFunds({
    required String rpcPass,
    required String uuid,
  }) => {
    'method': 'recover_funds_of_swap',
    'userpass': rpcPass,
    'params': {'uuid': uuid, 'use_recorded_tx': true},
  };

  static Map<String, dynamic> withdraw({
    required String rpcPass,
    required String coin,
    required String to,
    Decimal? amount,
    bool max = false,
  }) {
    if (max == (amount != null) || (amount != null && amount <= Decimal.zero)) {
      throw ArgumentError(
        'Provide a positive amount or max=true, exclusively.',
      );
    }
    return {
      'method': 'withdraw',
      'mmrpc': '2.0',
      'userpass': rpcPass,
      'params': {
        'coin': coin,
        'to': to,
        if (max) 'max': true else 'amount': amount!.toString(),
      },
    };
  }

  // These methods are legacy RPCs in both the pinned SDK and Reloaded. Their
  // arguments belong at the top level, without an mmrpc 2.0 envelope.
  static Map<String, dynamic> broadcast({
    required String rpcPass,
    required String coin,
    required String txHex,
    Map<String, dynamic>? txJson,
  }) => {
    'method': 'send_raw_transaction',
    'userpass': rpcPass,
    'coin': coin,
    'tx_hex': txHex,
    'tx_json': ?txJson,
  };

  static Map<String, dynamic> rawTransaction({
    required String rpcPass,
    required String coin,
    required String txHash,
  }) => {
    'method': 'get_raw_transaction',
    'mmrpc': '2.0',
    'userpass': rpcPass,
    'params': {'coin': coin, 'tx_hash': txHash},
  };
}
