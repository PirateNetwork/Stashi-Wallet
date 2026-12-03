import 'package:komodo_defi_types/komodo_defi_types.dart';

enum KdfArrrActivationPhase { preparing, downloading, scanning, finishing }

typedef KdfArrrActivationProgress = ({
  KdfArrrActivationPhase phase,
  int? percent,
});

/// Tracks one activation attempt. KDF reports progress against a target height
/// and emits an initial height for each pass. The first observed height can
/// already include work done before the first poll.
class KdfArrrActivationProgressTracker {
  KdfArrrActivationPhase? _pass;
  int? _startHeight;

  KdfArrrActivationProgress update(ActivationProgress update) {
    final details = update.progressDetails;
    final phase = switch (details?.currentStep) {
      ActivationStep.blockchainSync => KdfArrrActivationPhase.downloading,
      ActivationStep.database => KdfArrrActivationPhase.scanning,
      ActivationStep.processing
          when details?.additionalInfo['phase'] == 'requestingWalletBalance' ||
              details?.additionalInfo['phase'] == 'finishing' =>
        KdfArrrActivationPhase.finishing,
      ActivationStep.complete => KdfArrrActivationPhase.finishing,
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
        final start = _startHeight ?? current;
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
