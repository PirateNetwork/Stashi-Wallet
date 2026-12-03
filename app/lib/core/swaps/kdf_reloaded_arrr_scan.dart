import 'dart:async';
import 'dart:io' show HttpException, SocketException;
import 'dart:math' show max, min;

import 'package:komodo_defi_rpc_methods/komodo_defi_rpc_methods.dart'
    show TaskEnableZhtlcStatus;
import 'package:komodo_defi_types/komodo_defi_type_utils.dart'
    show tryParseJson;
import 'package:komodo_defi_types/komodo_defi_types.dart'
    show ActivationProgress, ActivationProgressDetails, ActivationStep;

import '../ffi/generated/models.dart' show WalletMeta;

const _saplingActivationHeight = 152855;

// Wire identifiers from KDF Reloaded's InitStandaloneCoinError. Keep server-supplied
// error messages and data out of the exported debug log.
const _arrrActivationRpcCodes = {
  'CoinCreationError',
  'CoinIsAlreadyActivated',
  'TaskTimedOut',
  'NoSuchTask',
  'CoinConfigIsNotFound',
  'CoinProtocolParseError',
  'UnexpectedCoinProtocol',
  'SwapEvidenceNodeNotInList',
  'Transport',
  'Internal',
};

/// Returns a fixed diagnostic code from KDF's structured activation error.
String kdfArrrActivationErrorCode(Object? details) {
  final failure = switch (details) {
    {'error_type': String()} => details,
    {'error': final Map<Object?, Object?> error} => error,
    _ => null,
  };
  return switch (failure) {
    {
      'error_type': 'CoinCreationError',
      'error_data': {'error': 'ZCashParamsNotFound'},
    } =>
      'ZCashParamsNotFound',
    {'error_type': final String code}
        when _arrrActivationRpcCodes.contains(code) =>
      code,
    _ => 'unknown',
  };
}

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

  int get firstBlockHeight => max(
    requestedHeight ?? _saplingActivationHeight,
    _saplingActivationHeight,
  );

  /// Keep polling the same native task when Lightwalletd or the local RPC
  /// is temporarily unavailable. Starting another task can queue behind it.
  Stream<ActivationProgress> activate(
    FutureOr<Map<String, dynamic>> Function(Map<String, dynamic>) request,
    Map<String, dynamic> params, {
    Duration pollingInterval = const Duration(seconds: 1),
  }) async* {
    const task = 'task::enable_z_coin';
    final init = await request({
      'mmrpc': '2.0',
      'method': '$task::init',
      'params': {'ticker': 'ARRR', 'activation_params': params},
    });
    if (init case {'result': {'task_id': final int taskId}} when taskId >= 0) {
      final statusRequest = TaskEnableZhtlcStatus(
        taskId: taskId,
        // If a reply is lost, the next poll can still observe completion.
        forgetIfFinished: false,
      );
      while (true) {
        final Map<String, dynamic> status;
        try {
          status = await request(statusRequest.toJson());
        } on Exception catch (error) {
          if (error is! TimeoutException &&
              error is! SocketException &&
              error is! HttpException) {
            rethrow;
          }
          yield _arrrActivationUpdate(null, retrying: true);
          await Future<void>.delayed(pollingInterval);
          continue;
        }
        if (status case {
          'result': {'status': 'Ok', 'details': final details},
        }) {
          verifyResult(details);
          yield ActivationProgress.success();
          return;
        }
        if (status case {
          'result': {'status': 'InProgress', 'details': final details},
        }) {
          yield _arrrActivationUpdate(details);
        } else {
          yield _arrrActivationFailure(status);
          return;
        }
        await Future<void>.delayed(pollingInterval);
      }
    } else {
      yield _arrrActivationFailure(init);
    }
  }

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
    final expected = firstBlockHeight;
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

ActivationProgress _arrrActivationUpdate(
  Object? details, {
  bool retrying = false,
}) {
  final step = switch (details) {
    _ when retrying => ActivationStep.connection,
    {'TemporaryError': String()} => ActivationStep.connection,
    {'UpdatingBlocksCache': _} => ActivationStep.blockchainSync,
    {'BuildingWalletDb': _} => ActivationStep.database,
    'RequestingWalletBalance' || 'Finishing' => ActivationStep.processing,
    _ => ActivationStep.initialization,
  };
  final heights = switch (details) {
    {'UpdatingBlocksCache': final heights} ||
    {'BuildingWalletDb': final heights} => heights,
    _ => null,
  };
  return ActivationProgress(
    status: 'ARRR',
    progressDetails: ActivationProgressDetails(
      currentStep: step,
      stepCount: 4,
      additionalInfo: {
        if (heights case {
          'current_scanned_block': final int current,
          'latest_block': final int latest,
        }) ...{
          'currentScannedBlock': current,
          'latestBlock': latest,
        },
      },
    ),
  );
}

ActivationProgress _arrrActivationFailure(Map<String, dynamic> reply) {
  final details = switch (reply) {
    {'result': {'status': 'Error', 'details': final details}} => details,
    {'message': final String wrapped} => tryParseJson(wrapped),
    _ => reply,
  };
  final code = kdfArrrActivationErrorCode(details);
  return ActivationProgress.error(message: code, errorCode: code);
}
