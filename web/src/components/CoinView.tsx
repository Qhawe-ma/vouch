"use client";

import type { ReactNode } from "react";
import Link from "next/link";
import { useState } from "react";
import { GRADUATION_MULTIPLE, HYPE_USD_REFERENCE, TOKEN_SUPPLY } from "@shared/constants";
import { useNow } from "@/app/providers";
import { Icon } from "@/components/Icon";
import { FeeReadout } from "@/components/FeeReadout";
import { CoinMark } from "@/components/Mark";
import { PriceChart } from "@/components/PriceChart";
import { TradeTicket } from "@/components/TradeTicket";
import { TradesPanel } from "@/components/TradesPanel";
import { Usd } from "@/components/Usd";
import { displayStage, STAGE_LABEL, type Coin } from "@/lib/data";
import { formatAge, formatHype, formatTokens, shortAddress } from "@/lib/format";

export function CoinView({ coin }: { coin: Coin | null }) {
  const now = useNow();
  if (!coin) {
    return (
      <div>
        <h1 className="text-2xl font-medium tracking-[-0.03em]">Coin not in the sample list</h1>
        <p className="mt-2 max-w-lg text-sm leading-relaxed text-ink-soft">
          This address is not one of the stand-in coins. A live coin would be read from LaunchLens once that address is set.
        </p>
        <Link href="/" className="mt-4 inline-block text-sm text-brand">
          Back to coins
        </Link>
      </div>
    );
  }

  const stage = displayStage(coin);
  const pct = Math.min(100, coin.graduationProgressBps / 100);
  const move = priceMove(coin);

  return (
    <div className="flex flex-col gap-5 lg:gap-space-lg">
      <div className="hidden flex-col gap-space-sm sm:flex sm:flex-row sm:items-center sm:justify-between">
        <nav className="flex items-center gap-space-xs font-body-sm text-body-sm text-on-surface-variant">
          <Link href="/" className="hover:text-on-surface">
            Coins
          </Link>
          <Icon name="chevron_right" className="text-[16px] text-outline" />
          <span className="font-medium text-on-surface">{coin.name}</span>
        </nav>
        <div className="inline-flex items-center gap-space-sm rounded-lg bg-surface-container-low px-3 py-1.5 font-body-sm text-body-sm text-on-surface-variant">
          <span className="h-1.5 w-1.5 shrink-0 rounded-full bg-primary" />
          <span>Sample data. Contracts not deployed; prices, progress, and fees are stand-ins.</span>
        </div>
      </div>

      <div className="grid grid-cols-1 items-start gap-5 lg:grid-cols-12 lg:gap-space-lg">
        <div className="flex min-w-0 flex-col gap-5 lg:col-span-8 lg:gap-space-lg">
          <section className="flex flex-col gap-3 lg:gap-space-lg lg:rounded-xl lg:bg-surface-container lg:p-space-lg lg:shadow-sm">
            <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between sm:gap-space-md">
              <div className="flex min-w-0 items-center gap-3 sm:gap-space-md">
                <CoinMark seed={coin.symbol} size={48} />
                <div className="flex min-w-0 flex-col gap-1">
                  <div className="flex flex-wrap items-center gap-2">
                    <h1 className="truncate font-headline-sm text-headline-sm text-on-surface lg:font-headline-md lg:text-headline-md">
                      {coin.name}
                    </h1>
                    <span className="font-mono-sm text-mono-sm text-on-surface-variant">{coin.symbol}</span>
                    {coin.mode === "no-jeet" ? (
                      <span className="rounded-lg bg-primary/15 px-2 py-0.5 font-label-xs text-label-xs text-primary">No-jeet</span>
                    ) : (
                      <span className="rounded-lg bg-surface-container-high px-2 py-0.5 font-label-xs text-label-xs text-on-surface-variant">
                        Plain
                      </span>
                    )}
                    <span
                      className={`rounded-lg px-2 py-0.5 font-label-xs text-label-xs ${
                        stage === "graduated"
                          ? "bg-surface-container-high text-secondary"
                          : stage === "about_to_graduate"
                            ? "bg-secondary-container/25 text-secondary"
                            : "bg-surface-container-high text-secondary"
                      }`}
                    >
                      {STAGE_LABEL[stage]}
                    </span>
                    <span className="font-mono-sm text-mono-sm text-outline">{formatAge(coin.poolCreatedAt, now)}</span>
                  </div>
                  <AddressLine address={coin.id} />
                </div>
              </div>
              <div className="flex flex-col gap-0.5 sm:items-end">
                <span className="font-label-xs text-label-xs uppercase text-outline">Price</span>
                <div className="font-mono-lg text-mono-lg text-on-surface">
                  <Usd hype={coin.priceHype} />
                </div>
                <div className="font-mono-sm text-mono-sm tabular-nums text-primary lg:text-primary">
                  <span className="text-on-surface-variant lg:text-primary">{formatHype(coin.priceHype)} HYPE</span>
                </div>
              </div>
            </div>
            <div className="hidden items-center justify-between rounded-lg bg-surface-container-low px-3 py-2 lg:flex">
              <span className="font-body-sm text-body-sm text-on-surface-variant">
                Dollars use ${HYPE_USD_REFERENCE} per HYPE, the plan&apos;s reference on 1 Dec 2026. Not a live feed.
              </span>
              {move && <span className="font-mono-sm text-mono-sm tabular-nums text-secondary">{move}</span>}
            </div>
          </section>

          <PriceChart points={coin.prices} />

          <section className="grid grid-cols-2 gap-3 sm:grid-cols-4 sm:gap-space-md">
            <Stat label="Market cap" value={<Usd hype={coin.marketCapHype} />} detail={`${formatHype(coin.marketCapHype, 2)} HYPE`} />
            <div className="flex flex-col gap-1 rounded-xl bg-surface-container p-3.5 shadow-sm sm:p-4">
              <span className="font-label-xs text-label-xs uppercase text-outline">Progress</span>
              <div className="flex items-baseline justify-between gap-2 sm:justify-start">
                <span className="font-mono-md text-mono-md tabular-nums text-primary">{pct.toFixed(pct >= 10 ? 0 : 1)}%</span>
                <span className="hidden font-mono-sm text-mono-sm text-on-surface-variant sm:inline">
                  {coin.graduationProgressBps.toLocaleString("en-US")} bps
                </span>
              </div>
              <div className="mt-1 h-1.5 overflow-hidden rounded-full bg-surface-container-high">
                <div className="h-full rounded-full bg-primary-container" style={{ width: `${pct}%` }} />
              </div>
              <span className="font-body-sm text-body-sm text-on-surface-variant sm:hidden">
                {coin.graduationProgressBps.toLocaleString("en-US")} bps
              </span>
            </div>
            <Stat label="Supply" value={formatTokens(TOKEN_SUPPLY)} detail="Fixed, minted once" />
            <Stat label="Seed HYPE" value={formatHype(coin.seedHype, 2)} detail="Sample, not a lens read" />
          </section>
          <p className="font-body-sm text-body-sm text-on-surface-variant">
            Progress is seed HYPE collected against the seed HYPE at the {GRADUATION_MULTIPLE}× line. It is not a dollar market cap.
            {stage === "graduated" && " Graduated is cosmetic. The fee does not change, and nothing migrates."}
          </p>
          {coin.mode === "no-jeet" ? (
            <FeeReadout poolCreatedAt={coin.poolCreatedAt} />
          ) : (
            <p className="rounded-xl bg-surface-container p-4 font-body-md text-body-md text-on-surface-variant">
              Plain mode. Buyers receive the coins from the swap. The only fee is 1% of the HYPE, paid to the treasury. Nothing is locked.
            </p>
          )}
          <TradesPanel coin={coin} />
        </div>
        <div className="lg:sticky lg:top-24 lg:col-span-4">
          <TradeTicket coin={coin} />
        </div>
      </div>
    </div>
  );
}

function priceMove(coin: Coin): string | null {
  const first = coin.prices[0]?.price;
  const last = coin.prices[coin.prices.length - 1]?.price;
  if (!first || !last) return null;
  const pct = ((last - first) / first) * 100;
  if (!Number.isFinite(pct)) return null;
  const sign = pct > 0 ? "+" : "";
  return `${sign}${pct.toFixed(1)}% (${formatAge(coin.poolCreatedAt, coin.prices[coin.prices.length - 1].t)})`;
}

function Stat({ label, value, detail }: { label: string; value: ReactNode; detail: string }) {
  return (
    <div className="flex flex-col gap-1 rounded-xl bg-surface-container p-3.5 shadow-sm sm:p-4">
      <dt className="font-label-xs text-label-xs uppercase text-outline">{label}</dt>
      <dd className="font-mono-md text-mono-md text-on-surface">{value}</dd>
      <dd className="font-body-sm text-body-sm text-on-surface-variant">{detail}</dd>
    </div>
  );
}

function AddressLine({ address }: { address: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <p className="flex flex-wrap items-center gap-space-sm">
      <span className="font-mono-sm text-mono-sm text-on-surface-variant">{shortAddress(address)}</span>
      <button
        type="button"
        className="inline-flex items-center gap-1 rounded bg-surface-container-high px-2 py-0.5 font-label-xs text-label-xs text-on-surface-variant hover:text-on-surface"
        onClick={async () => {
          try {
            await navigator.clipboard.writeText(address);
            setCopied(true);
          } catch {
            setCopied(false);
          }
        }}
      >
        <Icon name="content_copy" className="text-[13px]" />
        {copied ? "Copied" : "Copy"}
      </button>
      <span className="hidden font-body-sm text-body-sm text-outline sm:inline">Sample address</span>
    </p>
  );
}
