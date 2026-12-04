import 'package:komodo_defi_types/komodo_defi_types.dart';

enum KdfArrrActivationPhase {
  preparing,
  downloading,
  scanning,
  retrying,
  finishing,
  failed,
}

typedef KdfArrrActivationProgress = ({
  KdfArrrActivationPhase phase,
  int? percent,
});

/// Tracks one activation attempt against the requested scan range. A cache
/// hit or reconnect can make the first poll start partway through that range.
class KdfArrrActivationProgressTracker {
  KdfArrrActivationProgressTracker({this.firstBlockHeight});

  final int? firstBlockHeight;
  KdfArrrActivationPhase? _pass;
  int? _startHeight;

  KdfArrrActivationProgress update(ActivationProgress update) {
    final details = update.progressDetails;
    final phase = switch (details) {
      ActivationProgressDetails(currentStep: ActivationStep.connection) =>
        KdfArrrActivationPhase.retrying,
      ActivationProgressDetails(currentStep: ActivationStep.blockchainSync) =>
        KdfArrrActivationPhase.downloading,
      ActivationProgressDetails(currentStep: ActivationStep.database) =>
        KdfArrrActivationPhase.scanning,
      ActivationProgressDetails(
        currentStep: ActivationStep.complete || ActivationStep.processing,
      ) =>
        KdfArrrActivationPhase.finishing,
      _ => KdfArrrActivationPhase.preparing,
    };
    int? percent;
    if (phase == KdfArrrActivationPhase.downloading ||
        phase == KdfArrrActivationPhase.scanning) {
      if (_pass != phase) {
        _pass = phase;
        _startHeight = null;
      }
      if (details?.additionalInfo
          case {
            'currentScannedBlock': final int current,
            'latestBlock': final int target,
          }
          when current >= 0 && current <= target && target <= 0xffffffff) {
        final start =
            _startHeight ??
            (firstBlockHeight == null ? current : firstBlockHeight! - 1);
        if (current < start) {
          _startHeight = current;
          percent = 0;
        } else if (start < target) {
          _startHeight = start;
          // The task's completion result, not this estimate, releases funds.
          percent = ((current - start) * 100 ~/ (target - start)).clamp(0, 99);
        }
      }
    }
    return (phase: phase, percent: percent);
  }
}
