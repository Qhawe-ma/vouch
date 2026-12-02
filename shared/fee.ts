import { FEE_WINDOW_SECONDS, PIPS } from "./constants";

/** Matches FullMath.mulDivRoundingUp. */
export function mulDivRoundingUp(a: bigint, b: bigint, denominator: bigint): bigint {
  return (a * b + denominator - 1n) / denominator;
}

/** Platform HYPE fee. `pips` is hook.swapFeePips(), which starts at 10_000. */
export function hypeFee(gross: bigint, pips: bigint): bigint {
  if (pips === 0n || gross === 0n) return 0n;
  return mulDivRoundingUp(gross, pips, BigInt(PIPS));
}

/** No-jeet skim of the coins the pool outputs. bps * 100 = pips. */
export function coinSkim(poolOut: bigint, feeBps: number): bigint {
  if (feeBps <= 0 || poolOut === 0n) return 0n;
  return mulDivRoundingUp(poolOut, BigInt(feeBps) * 100n, BigInt(PIPS));
}

/**
 * No-jeet coin buy fee, in basis points.
 * From 0 to 24 hours: fee_bps = 5000 − (4900 × elapsed) ÷ 86,400
 * After that: 100 bps, flat.
 * Integer division rounds the amount taken off down, so the fee stays on or above the line.
 */
export function coinFeeBps(elapsedSeconds: number): number {
  const elapsed = Number.isFinite(elapsedSeconds) ? Math.floor(elapsedSeconds) : 0;
  if (elapsed >= FEE_WINDOW_SECONDS) return 100;
  if (elapsed <= 0) return 5000;
  return 5000 - Math.floor((4900 * elapsed) / FEE_WINDOW_SECONDS);
}

export function feePercentLabel(bps: number): string {
  return `${(bps / 100).toFixed(2)}%`;
}
