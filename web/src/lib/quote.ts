import { MAX_SWAP_FEE_PIPS } from "@shared/constants";
import { coinSkim, hypeFee } from "@shared/fee";
import { parseEther } from "viem";

export type BuyQuote = {
  gross: bigint;
  treasury: bigint;
  toPool: bigint;
  tokensFromPool: bigint;
  coinFee: bigint;
  toWallet: bigint;
  locked: bigint;
  minimumToWallet: bigint;
  feeIsLocked: boolean;
  /** True when toWallet came from V4Quoter rather than the displayed price. */
  quoted: boolean;
};

export type SellQuote = {
  tokensIn: bigint;
  poolHype: bigint;
  treasury: bigint;
  toWallet: bigint;
  minimumHype: bigint;
  quoted: boolean;
};

/**
 * Exact-in split at a displayed price, using the hook's rounding.
 * Buy: 1% (or the current pip rate) of the gross HYPE is taken before the swap.
 * The coin fee is then a skim of the coins the pool outputs.
 * Sell: 1% of the HYPE the pool outputs. The seller receives the rest.
 * There is no coin fee on a sell.
 */
export function illustrativeBuy(input: {
  hype: string;
  priceHype: number;
  slippagePct: number;
  coinFeeBps: number;
  lockFee: boolean;
  swapFeePips?: number;
}): BuyQuote | null {
  const gross = parseAmount(input.hype);
  const priceWei = priceToWei(input.priceHype);
  if (gross === null || priceWei === null || gross === 0n) return null;
  const pips = BigInt(input.swapFeePips ?? MAX_SWAP_FEE_PIPS);
  const treasury = hypeFee(gross, pips);
  const toPool = gross - treasury;
  const tokensFromPool = (toPool * 10n ** 18n) / priceWei;
  const coinFee = coinSkim(tokensFromPool, input.coinFeeBps);
  const toWallet = tokensFromPool - coinFee;
  return {
    gross,
    treasury,
    toPool,
    tokensFromPool,
    coinFee,
    toWallet,
    locked: input.lockFee ? coinFee : 0n,
    minimumToWallet: applySlippage(toWallet, input.slippagePct),
    feeIsLocked: input.lockFee && coinFee > 0n,
    quoted: false,
  };
}

export function illustrativeSell(input: {
  tokens: string;
  priceHype: number;
  slippagePct: number;
  swapFeePips?: number;
}): SellQuote | null {
  const tokensIn = parseAmount(input.tokens);
  const priceWei = priceToWei(input.priceHype);
  if (tokensIn === null || priceWei === null || tokensIn === 0n) return null;
  const poolHype = (tokensIn * priceWei) / 10n ** 18n;
  const pips = BigInt(input.swapFeePips ?? MAX_SWAP_FEE_PIPS);
  const treasury = hypeFee(poolHype, pips);
  const toWallet = poolHype - treasury;
  return {
    tokensIn,
    poolHype,
    treasury,
    toWallet,
    minimumHype: applySlippage(toWallet, input.slippagePct),
    quoted: false,
  };
}

/** Smoke-test rounding: amount * (10_000 - slippageBps) / 10_000. */
export function applySlippage(amount: bigint, slippagePct: number): bigint {
  if (!Number.isFinite(slippagePct) || slippagePct <= 0) return amount;
  const bps = Math.min(10_000, Math.round(slippagePct * 100));
  return (amount * BigInt(10_000 - bps)) / 10_000n;
}

export function parseAmount(value: string): bigint | null {
  const trimmed = value.trim();
  if (!/^\d+(\.\d+)?$/.test(trimmed)) return null;
  try {
    return parseEther(trimmed);
  } catch {
    return null;
  }
}

function priceToWei(priceHype: number): bigint | null {
  if (!(priceHype > 0) || !Number.isFinite(priceHype)) return null;
  const wei = Math.round(priceHype * 1e18);
  if (wei <= 0) return null;
  return BigInt(wei);
}
