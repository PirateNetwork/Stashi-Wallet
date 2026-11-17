import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'transport_change_barrier.dart';

/// Re-evaluate background warmup after a transport change, including a failed
/// change that leaves the previous transport selected.
final externalNetworkSessionsReadyProvider = Provider<bool>((ref) {
  final subscription = transportChangeBarrier.changes.listen((_) {
    if (ref.mounted) ref.invalidateSelf();
  });
  ref.onDispose(() => unawaited(subscription.cancel()));
  return !transportChangeBarrier.isChanging;
});
