# Swap and Trade

[Previous: Send and receive](send-receive.md) | [Guide contents](README.md) | [Next: Keys and accounts](keys-and-accounts.md)

Stashi Wallet can swap ARRR for LTC or vARRR in supported builds. **Swap** opens by default and matches against existing offers. **Trade** adds the order book, charts, and market and limit order controls. Use a wallet that can spend funds.

## Open Swap

1. Select the wallet you want to use.
2. Open **Wallets > Swap**, or choose **More tools > Swap** from Home.
3. Use the **Swap** tab for a market swap. Select **Trade** for the order book or a limit order.

| Mobile | Desktop |
|---|---|
| ![Swap on mobile with LTC available and quick amount buttons](images/swap-compose-mobile.png) | ![Swap on desktop with a quote and the Review swap button](images/swap-compose-desktop.png) |

Screenshots use example balances, prices, and order activity. Your available offers and fees will vary.

### Connections and privacy

**Komodo Swaps** is enabled by default under **Settings > Privacy and Network > External connections**. Switch it off to disable Swap and Trade. Turning off **Allow external services** also disables swaps. Let active swaps finish before switching off access.

Swaps are available in Direct mode and while the wallet uses Tor. With Tor selected, wallet synchronisation stays on Tor and the swap engine connects directly when you open Swap. Swap peers and the blockchain servers used by the swap engine can see your IP address. Swaps are unavailable with I2P and SOCKS5.

<!-- page-break -->

## Fund a swap or withdraw funds

1. Select the asset you want to pay with and check the balance shown on the form.
2. To add funds, select **Add** beside the balance, such as **Add LTC**. You can also expand **Manage swap funds** and select **Deposit**, then choose the asset.
3. Verify the asset, network, and displayed deposit address before sending. Wait for the deposit to confirm and become available. Funding a swap balance leaves you free to review the order before approving it.
4. To move funds out, choose **Manage swap funds > Withdraw**. Select the asset, check the destination address and amount, and review the network fee before sending.

Some ARRR can appear in both the main wallet balance and the swap balance. They can represent the same funds. Use the balance shown for your chosen funding source to size the order.

![Expanded Manage swap funds on mobile with ARRR, vARRR, and LTC balances and deposit and withdrawal controls](images/swap-funds-mobile.png)

<!-- page-break -->

## Review and confirm a market swap

1. Choose the asset to pay with and the asset to receive. Use the arrows between the fields to reverse the direction.
2. Enter an amount or use **25%**, **50%**, **75%**, or **Max**. The quick amounts account for fees. **Max** can be capped by the available offers and your price protection.
3. Open **Rate and fees** to see the estimated rate, costs, and minimum receive amount. **Price protection** limits how far the trade can move from the quoted rate when matching offers.
4. Select **Review swap**. Check **Total you pay**, **Estimated receive**, the minimum, the receiving destination, and the fees. The network fees can include fees in both assets and a separate delivery fee when it applies.
5. If the quote expires, Stashi refreshes it in place and pauses confirmation while it checks the price and fees. Review the updated figures before choosing **Confirm swap**.

![Swap review on desktop showing the amount paid, estimated receive, fees, and Confirm swap](images/swap-review-desktop.png)

<!-- page-break -->

## Use Trade for market or limit orders

1. Open **Trade**, choose the pair, then select **Buy** or **Sell**. These directions refer to ARRR.
2. Select **Market** to use available offers within your **Slippage** setting. Select **Limit** to set the highest price you will pay when buying or the lowest price you will accept when selling. The price is shown in the other asset per ARRR.
3. Enter the amount and check the receiving destination. On mobile, use **Order**, **Order book**, and **Chart** to switch panels. On desktop, they can appear side by side.
4. Review and place the order. A limit order can match existing offers within your limit and leave a qualifying remainder on the order book. Keep Stashi open and online while you want the order to be available for matches.

The **Order book** shows current offers. **Depth** groups available volume by price. **Price** shows reference market history, while the order book supplies the prices used to quote swaps.

| Mobile | Desktop |
|---|---|
| ![Trade order book on mobile showing bids, asks, and price grouping](images/trade-order-book-mobile.png) | ![Trade on desktop showing depth, the order book, and a market order ticket](images/trade-desktop.png) |

<!-- page-break -->

## Track fills and cancel an unfilled order

1. Keep Stashi open and online during matching and settlement. You can leave the progress screen and return through **Orders & settlement** or **Recent swaps**.
2. Read the fill timeline. New updates appear at the top. **Time in step** shows how long a fill spent in a state based on when Stashi saw the update. Fills can overlap when each can be funded independently. Other fills wait in the queue.
3. To stop the remainder from matching, choose **Cancel unfilled order** where available. Matched fills continue settling and unused funds stay in the swap balance. When the action is disabled, hover on desktop or press and hold on mobile to see why.

A settled fill means the exchange finished for that fill. The order can still be waiting for other fills, delivery to your chosen destination, or a final confirmation. Check the order status and the destination balance.

![A swap fill timeline showing the latest status first and the time spent in earlier steps](images/swap-fill-timeline-desktop.png)

<!-- page-break -->

## Check an interrupted swap

1. Reopen the original order under **Orders & settlement** or **Recent swaps**.
2. If the order shows **Needs attention** or **Refund pending**, open its details and choose **Check recovery** when available. Read the updated status before starting another order or sending funds again.
3. A matching timeout can end an attempt before a fill starts. If a matched fill is **Refund pending**, funds can remain locked until the refund window opens and the refund confirms. Follow the timing shown for that fill when available.
4. Check the balance or receiving destination after delivery or refund confirms. If the status remains unclear, use the order ID and current status when asking for support.

Fees already spent on the blockchain are paid to the network and are outside the refund amount.

![Refund pending on mobile showing the refund window for a fill and the Check recovery button](images/swap-refund-mobile.png)
