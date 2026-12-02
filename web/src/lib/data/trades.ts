import { EXPLORER_URL, MAX_SWAP_FEE_PIPS } from "@shared/constants";
import { coinFeeBps } from "@shared/fee";
import { formatUnits } from "viem";
import { illustrativeBuy, illustrativeSell } from "@/lib/quote";
import type { Coin } from "./types";

/**
 * One sample trade, shaped as the join an indexer would make:
 * FeeTaken(isBuy, hypeAmount, fee) for the HYPE side,
 * and, on a no-jeet buy, CoinFeeTaken(buyer, tokensBought, fee, unlockAt, escrowed).
 * Plain buys and sells have no coin-fee event. The wallet on those is a stand-in
 * for the swap sender, which FeeTaken does not include.
 * txHash is a sample id, not a transaction on Elysium.
 */
export type SampleTrade = {
  sample: true;
  id: string;
  time: number;
  isBuy: boolean;
  hypeAmount: number;
  hypeFee: number;
  wallet: string;
  tokens: number;
  coinFee?: number;
  escrowed?: boolean;
  unlockAt?: number;
  txHash: `0x${string}`;
};

const SAMPLE_WALLETS = [
  "0x11111111111111111111111111111111111100a1",
  "0x11111111111111111111111111111111111100a2",
  "0x11111111111111111111111111111111111100a3",
];

export function tradesFor(coin: Coin): SampleTrade[] {
  const end = coin.prices[coin.prices.length - 1]?.t ?? coin.poolCreatedAt;
  const span = Math.max(end - coin.poolCreatedAt, 60_000);
  const moments = [0.08, 0.45, 0.82].map((part) => coin.poolCreatedAt + span * part);
  const specs: Array<{ isBuy: boolean; hype: string; time: number; wallet: string }> = [
    { isBuy: true, hype: "0.5", time: moments[0], wallet: SAMPLE_WALLETS[0] },
    { isBuy: true, hype: "1.2", time: moments[1], wallet: SAMPLE_WALLETS[1] },
    { isBuy: false, hype: "0", time: moments[2], wallet: SAMPLE_WALLETS[2] },
  ];
  if (span < 30 * 60_000) specs.splice(1, 1);

  const rows: SampleTrade[] = [];
  let bought = 0;
  specs.forEach((spec, index) => {
    const price = priceAt(coin, spec.time);
    const elapsed = Math.max(0, Math.floor((spec.time - coin.poolCreatedAt) / 1000));
    const feeBps = coin.mode === "no-jeet" ? coinFeeBps(elapsed) : 0;
    const lockFee = coin.mode === "no-jeet" && elapsed < 86_400;
    if (spec.isBuy) {
      const quote = illustrativeBuy({
        hype: spec.hype,
        priceHype: price,
        slippagePct: 0,
        coinFeeBps: feeBps,
        lockFee,
        swapFeePips: MAX_SWAP_FEE_PIPS,
      });
      if (!quote) return;
      bought += Number(formatUnits(quote.tokensFromPool, 18));
      rows.push({
        sample: true,
        id: `${coin.id}-buy-${index}`,
        time: spec.time,
        isBuy: true,
        hypeAmount: Number(formatUnits(quote.gross, 18)),
        hypeFee: Number(formatUnits(quote.treasury, 18)),
        wallet: spec.wallet,
        tokens: Number(formatUnits(quote.tokensFromPool, 18)),
        ...(feeBps > 0
          ? {
              coinFee: Number(formatUnits(quote.coinFee, 18)),
              escrowed: lockFee,
              unlockAt: lockFee ? Math.floor(spec.time / 1000) + 86_400 : undefined,
            }
          : {}),
        txHash: sampleHash(coin.id, index),
      });
      return;
    }
    const sellTokens = bought > 0 ? bought * 0.35 : 100_000;
    const quote = illustrativeSell({
      tokens: trimAmount(sellTokens),
      priceHype: price,
      slippagePct: 0,
      swapFeePips: MAX_SWAP_FEE_PIPS,
    });
    if (!quote) return;
    rows.push({
      sample: true,
      id: `${coin.id}-sell-${index}`,
      time: spec.time,
      isBuy: false,
      hypeAmount: Number(formatUnits(quote.poolHype, 18)),
      hypeFee: Number(formatUnits(quote.treasury, 18)),
      wallet: spec.wallet,
      tokens: Number(formatUnits(quote.tokensIn, 18)),
      txHash: sampleHash(coin.id, index),
    });
  });
  return rows.sort((a, b) => b.time - a.time);
}

export function tradeUrl(hash: string): string {
  return `${EXPLORER_URL}/tx/${hash}`;
}

function priceAt(coin: Coin, time: number): number {
  const points = coin.prices;
  if (points.length === 0) return coin.priceHype;
  if (time <= points[0].t) return points[0].price;
  const last = points[points.length - 1];
  if (time >= last.t) return last.price;
  for (let i = 1; i < points.length; i++) {
    const next = points[i];
    const prev = points[i - 1];
    if (time <= next.t) {
      const t = (time - prev.t) / Math.max(next.t - prev.t, 1);
      return prev.price + (next.price - prev.price) * t;
    }
  }
  return coin.priceHype;
}

function trimAmount(tokens: number): string {
  if (!Number.isFinite(tokens) || tokens <= 0) return "0";
  return tokens.toFixed(6).replace(/0+$/, "").replace(/\.$/, "");
}

function sampleHash(id: string, index: number): `0x${string}` {
  const tail = `${id.slice(2)}${index}`.replace(/[^0-9a-f]/gi, "0").slice(0, 8);
  return `0x${tail.padEnd(64, "0")}`;
}
