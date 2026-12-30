import '../../core/i18n/arb_text_localizer.dart';
import '../../core/swaps/swap_execution_status.dart';

String makerPauseMessage(List<MakerPause> reasons) => [
  for (final reason in reasons)
    switch (reason) {
      MakerPause.sync => 'Waiting for the ARRR swap wallet to sync.'.tr,
      MakerPause.servers =>
        'Waiting for reliable blockchain data from the servers.'.tr,
      MakerPause.confirmations =>
        'Waiting for pending transactions to confirm.'.tr,
      MakerPause.feeEstimate => 'Waiting for a network fee estimate.'.tr,
      MakerPause.minimumVolume =>
        'The remaining amount is too small at current network fees. Waiting for fees to drop.'
            .tr,
      MakerPause.volumeRead =>
        'Waiting for the swap wallet to verify the available amount.'.tr,
      MakerPause.unknown =>
        'The swap engine did not give a recognized reason.'.tr,
    },
  'The unfilled amount returns to the order book automatically once all checks pass.'
      .tr,
].join(' ');
