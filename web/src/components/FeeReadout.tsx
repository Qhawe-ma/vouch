"use client";

import { FEE_WINDOW_SECONDS } from "@shared/constants";
import { coinFeeBps, feePercentLabel } from "@shared/fee";
import { useNow } from "@/app/providers";

export function currentFee(poolCreatedAt: number, now: number) {
  const elapsedSeconds = Math.max(0, Math.floor((now - poolCreatedAt) / 1000));
  return {
    elapsedSeconds,
    bps: coinFeeBps(elapsedSeconds),
    settled: elapsedSeconds >= FEE_WINDOW_SECONDS,
  };
}

export function FeeReadout({ poolCreatedAt }: { poolCreatedAt: number }) {
  const now = useNow();
  const fee = currentFee(poolCreatedAt, now);
  const elapsedHours = fee.elapsedSeconds / 3600;
  const marker = Math.min(fee.elapsedSeconds, FEE_WINDOW_SECONDS) / FEE_WINDOW_SECONDS;
  const x = 8 + marker * 584;
  const y = 8 + marker * 46;

  return (
    <section className="flex flex-col gap-3 rounded-xl bg-surface-container p-4 shadow-sm lg:gap-space-md lg:p-space-lg" aria-labelledby="coin-fee-heading">
      <div className="flex items-start justify-between gap-space-sm">
        <div className="flex flex-col gap-1">
          <h2 id="coin-fee-heading" className="font-label-xs text-label-xs uppercase text-outline">
            Coin fee now
          </h2>
          <span className="font-mono-lg text-mono-lg tabular-nums text-on-surface">{feePercentLabel(fee.bps)}</span>
        </div>
        <div className="flex flex-col items-end font-mono-sm text-mono-sm tabular-nums text-on-surface-variant">
          <span>{fee.bps.toLocaleString("en-US")} bps</span>
          <span>{fee.settled ? "Flat 1%" : `${elapsedHours.toFixed(2)}h into 24h`}</span>
        </div>
      </div>
      <div className="flex flex-col gap-2 rounded-xl bg-surface-container-low p-4">
        <div className="flex justify-between font-mono-sm text-mono-sm text-outline">
          <span>50%</span>
          <span>1%</span>
        </div>
        <svg viewBox="0 0 600 60" className="h-16 w-full overflow-visible text-primary" role="img" aria-label="Coin fee falling from 50 percent to 1 percent over 24 hours">
          <line x1="0" x2="600" y1="8" y2="54" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" />
          <circle cx={x} cy={y} r="10" fill="currentColor" fillOpacity="0.2" />
          <circle cx={x} cy={y} r="5" fill="currentColor" />
        </svg>
        <div className="flex justify-between font-mono-sm text-mono-sm text-outline">
          <span>0h</span>
          <span>24h</span>
        </div>
      </div>
      <p className="font-body-sm text-body-sm text-on-surface-variant">
        The fee starts at 50% and falls in a straight line to 1% over 24 hours from the pool&apos;s creation, then stays at 1%. Whole basis points only. The 1% HYPE treasury fee is separate, on the HYPE side of the trade.
      </p>
      <p className="rounded-lg bg-surface-container-low px-3 py-2 font-mono-sm text-mono-sm text-primary">
        fee_bps = 5000 - 4900 * elapsed / 86400
      </p>
      <p className="font-body-sm text-body-sm text-on-surface-variant">
        A 50% opening buy fee can be flagged as a honeypot by other trading apps. The fee here is the decaying coin fee, and it only applies in this pool.
      </p>
    </section>
  );
}
