import 'dart:math' show max, min;

import '../ffi/generated/models.dart' show WalletMeta;

const _saplingActivationHeight = 152855;

/// A mainnet Sapling scan for a specific wallet. Keep this anchor across
/// retries: Reloaded re-creates the scan state when the requested height changes.
class KdfReloadedArrrScan {
  KdfReloadedArrrScan({required int? birthdayHeight})
    : requestedHeight = birthdayHeight == 0 ? null : birthdayHeight {
    if (birthdayHeight != null &&
        (birthdayHeight < 0 || birthdayHeight > 0xffffffff)) {
      throw ArgumentError.value(birthdayHeight, 'birthdayHeight');
    }
  }

  factory KdfReloadedArrrScan.forWallet(
    WalletMeta wallet, {
    int? previousStartHeight,
  }) {
    if (wallet.watchOnly ||
        (wallet.networkType != null && wallet.networkType != 'mainnet')) {
      throw const FormatException(
        'ARRR swaps require a mainnet spending wallet.',
      );
    }
    final birthday = wallet.birthdayHeight;
    final start = min(birthday, previousStartHeight ?? birthday);
    return KdfReloadedArrrScan(
      birthdayHeight: start >= 0 && start < _saplingActivationHeight
          ? null
          : start,
    );
  }

  /// Null means start at Sapling activation.
  final int? requestedHeight;

  Map<String, Object> activationParams({
    required Iterable<Uri> lightwalletdServers,
    required String provingParamsDirectory,
  }) {
    final servers = <String>{};
    for (final server in lightwalletdServers) {
      if (server.scheme != 'https' ||
          server.host.isEmpty ||
          server.userInfo.isNotEmpty ||
          server.hasQuery ||
          server.hasFragment ||
          (server.path.isNotEmpty && server.path != '/')) {
        throw const FormatException(
          'KDF requires HTTPS lightwalletd endpoints.',
        );
      }
      servers.add(
        Uri(scheme: 'https', host: server.host, port: server.port).toString(),
      );
    }
    if (servers.isEmpty || provingParamsDirectory.trim().isEmpty) {
      throw const FormatException(
        'Set the ARRR servers and Sapling parameter directory.',
      );
    }
    final birthday = requestedHeight;
    return {
      'ticker': 'ARRR',
      'activation_params': {
        'mode': {
          'rpc': 'Light',
          'rpc_data': {
            'light_wallet_d_servers': servers.toList(growable: false),
            'sync_params': birthday == null ? 'earliest' : {'height': birthday},
            'skip_sync_params': false,
          },
        },
        'zcash_params_path': provingParamsDirectory,
        'required_confirmations': 2,
        'requires_notarization': false,
      },
    };
  }

  /// Validate the completed task's scan report. The fields describe the
  /// requested anchor; they are not independent evidence of chain validity.
  int verifyResult(Object? details) {
    final requested = requestedHeight ?? _saplingActivationHeight;
    final expected = max(requested, _saplingActivationHeight);
    if (details
        case {
          'ticker': 'ARRR',
          'current_block': final int tip,
          'first_sync_block': {
            'requested': final int reported,
            'actual': final int start,
            'is_pre_sapling': final bool preSapling,
          },
        }
        when reported == requested &&
            start == expected &&
            preSapling == (requested < _saplingActivationHeight) &&
            tip >= start) {
      return start;
    }
    throw const FormatException(
      'KDF did not confirm the requested ARRR scan height.',
    );
  }
}
