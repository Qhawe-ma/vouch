"use client";

import { LAUNCH_FEE_HYPE } from "@shared/constants";
import { coinFeeBps, feePercentLabel } from "@shared/fee";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { useNow } from "@/app/providers";
import { CoinMark } from "@/components/Mark";
import { displayStage, loadCatalog, mockCatalog, STAGE_LABEL, type Catalog, type Coin } from "@/lib/data";
import { Icon } from "@/components/Icon";
import { Usd } from "@/components/Usd";
import { formatAge, formatHype } from "@/lib/format";

const filters = [
  { id: "all", label: "All" },
  { id: "new", label: "New" },
  { id: "about_to_graduate", label: "About to graduate" },
  { id: "graduated", label: "Graduated" },
  { id: "no-jeet", label: "No-jeet" },
] as const;

type FilterId = (typeof filters)[number]["id"];

export function Explore() {
  const params = useSearchParams();
  const query = params.get("q") ?? "";
  const now = useNow();
  const [catalog, setCatalog] = useState<Catalog>(mockCatalog);
  const [status, setStatus] = useState<"ready" | "loading" | "error">("ready");
  const [filter, setFilter] = useState<FilterId>("all");

  useEffect(() => {
    let cancel = false;
    loadCatalog()
      .then((next) => {
        if (cancel) return;
        setCatalog(next);
        setStatus("ready");
      })
      .catch(() => {
        if (!cancel) setStatus("error");
      });
    return () => {
      cancel = true;
    };
  }, []);

  const coins = useMemo(() => {
    const q = query.trim().toLowerCase();
    return catalog.coins.filter((coin) => {
      const stage = displayStage(coin);
      if (filter === "no-jeet" && coin.mode !== "no-jeet") return false;
      if (filter !== "all" && filter !== "no-jeet" && stage !== filter) return false;
      if (!q) return true;
      return (
        coin.name.toLowerCase().includes(q) ||
        coin.symbol.toLowerCase().includes(q) ||
        coin.id.toLowerCase().includes(q)
      );
    });
  }, [catalog.coins, filter, query]);

  return (
    <div className="flex flex-col">
      <div className="mb-5 flex items-center gap-3 rounded-xl bg-surface-container-low px-3.5 py-2.5 md:mb-8 md:rounded-lg md:px-4">
        <Icon name="info" className="shrink-0 text-[18px] text-primary" />
        <p className="font-body-sm text-body-sm text-on-surface-variant">
          Sample data. The contracts are not deployed, and there is no indexer yet. Prices, progress, ages, and fees on these pages are labelled stand-ins.
        </p>
      </div>

      <div className="mb-5 hidden flex-col gap-1.5 md:mb-6 md:flex md:flex-row md:items-end md:justify-between">
        <div className="flex max-w-2xl flex-col gap-1.5">
          <h1 className="font-headline-lg text-headline-lg text-on-surface">Coins</h1>
          <p className="font-body-md text-body-md text-on-surface-variant">
            Each coin trades in the pool it was created in. Graduated is a label at about 16.8× the opening price. Nothing migrates.
          </p>
        </div>
        <span className="inline-flex items-center rounded-lg bg-surface-container-low px-3 py-1.5 font-mono-sm text-mono-sm text-on-surface-variant">
          {coins.length} showing
        </span>
      </div>

      <StatStrip coins={catalog.coins} />

      <div className="mb-6 mt-5 flex items-center justify-between gap-2 md:mt-0">
        <div role="tablist" aria-label="Filter coins" className="flex flex-1 items-center gap-2 overflow-x-auto py-0.5">
          {filters.map((item) => {
            const selected = filter === item.id;
            return (
              <button
                key={item.id}
                type="button"
                role="tab"
                aria-selected={selected}
                onClick={() => setFilter(item.id)}
                className={`shrink-0 rounded-lg px-3.5 py-2 font-body-sm text-body-sm transition-colors md:py-1.5 md:font-body-md md:text-body-md ${
                  selected
                    ? "bg-primary-container font-semibold text-on-primary md:bg-surface-container-high md:font-medium md:text-on-surface"
                    : "bg-surface-container text-on-surface-variant hover:bg-surface-container-high hover:text-on-surface md:bg-transparent"
                }`}
              >
                {item.label}
              </button>
            );
          })}
        </div>
        <span className="shrink-0 font-mono-sm text-mono-sm text-on-surface-variant md:hidden">{coins.length}</span>
      </div>

      {filter === "about_to_graduate" && (
        <p className="mt-3 text-[13px] leading-relaxed text-muted">
          The contracts do not define this stage. These rows are labelled by hand in the sample list. On a live coin, Graduated is only the hook&apos;s flag.
        </p>
      )}

      {filter === "graduated" && (
        <p className="mt-3 text-[13px] leading-relaxed text-muted">
          Graduated fires around 16.8× the opening price. The fee does not change, and the pool stays where it is.
        </p>
      )}

      {status === "loading" ? (
        <p className="py-16 text-sm text-muted">Loading coins.</p>
      ) : status === "error" ? (
        <div className="py-16">
          <p className="text-sm text-ink-soft">The coin list could not be loaded.</p>
          <button
            type="button"
            className="mt-3 h-9 border border-line-strong px-3 text-sm"
            onClick={() => {
              setStatus("loading");
              loadCatalog()
                .then((next) => {
                  setCatalog(next);
                  setStatus("ready");
                })
                .catch(() => setStatus("error"));
            }}
          >
            Try again
          </button>
        </div>
      ) : coins.length === 0 ? (
        <p className="py-16 text-sm text-muted">No coins match.</p>
      ) : (
        <>
          <ul className="grid grid-cols-1 gap-3 md:grid-cols-2 md:gap-4 lg:grid-cols-3">
            {coins.map((coin) => (
              <li key={coin.id}>
                <CoinCard coin={coin} now={now} />
              </li>
            ))}
          </ul>
          <SampleActivity coins={catalog.coins} now={now} />
        </>
      )}
    </div>
  );
}

function StatStrip({ coins }: { coins: Coin[] }) {
  const noJeet = coins.filter((coin) => coin.mode === "no-jeet").length;
  const graduated = coins.filter((coin) => displayStage(coin) === "graduated").length;
  const cells = [
    { label: "Sample coins", value: String(coins.length), detail: "This catalog" },
    { label: "No-jeet", value: String(noJeet), detail: "In the sample" },
    { label: "Graduated", value: String(graduated), detail: "Hook flag, about 16.8×" },
    { label: "Launch fee", value: <Usd hype={LAUNCH_FEE_HYPE} />, detail: `${LAUNCH_FEE_HYPE} HYPE · plan fallback` },
  ];
  return (
    <dl className="mb-5 grid grid-cols-2 gap-3 md:mb-8 lg:grid-cols-4">
      {cells.map((cell, index) => (
        <div key={cell.label} className="flex flex-col gap-1 rounded-xl bg-surface-container p-3.5 shadow-sm md:gap-1.5 md:bg-surface-container-low md:p-5">
          <dt className="font-label-xs text-label-xs uppercase tracking-wider text-on-surface-variant">{cell.label}</dt>
          <dd className={`font-mono-lg text-mono-lg tabular-nums ${index === 1 ? "text-primary" : index === 2 ? "text-secondary" : "text-on-surface"}`}>
            {cell.value}
          </dd>
          <dd className="font-body-sm text-body-sm text-on-surface-variant">{cell.detail}</dd>
        </div>
      ))}
    </dl>
  );
}

function SampleActivity({ coins, now }: { coins: Coin[]; now: number }) {
  const rows = [...coins].sort((a, b) => b.poolCreatedAt - a.poolCreatedAt);
  return (
    <section className="mt-8 rounded-xl bg-surface-container-low p-4 shadow-sm md:mt-10 md:p-6">
      <div className="mb-5 flex flex-col gap-1">
        <h2 className="font-headline-sm text-headline-sm text-on-surface">Sample activity</h2>
        <p className="font-body-sm text-body-sm text-on-surface-variant">Launches from this catalog. Not a live feed.</p>
      </div>
      <ul className="flex flex-col gap-1.5">
        {rows.map((coin) => {
          const elapsed = Math.max(0, Math.floor((now - coin.poolCreatedAt) / 1000));
          return (
            <li key={coin.id} className="flex items-center justify-between gap-4 rounded-lg bg-surface-container/50 px-4 py-3">
              <div className="flex min-w-0 flex-col gap-0.5">
                <span className="truncate font-body-md text-body-md font-medium text-on-surface">Launched {coin.name}</span>
                <span className="flex flex-wrap items-center gap-2 font-mono-sm text-mono-sm text-on-surface-variant tabular-nums">
                  <Usd hype={coin.priceHype} className="text-on-surface" />
                  <span>{formatHype(coin.priceHype)} HYPE</span>
                  {coin.mode === "no-jeet" ? (
                    <span className="rounded bg-primary-container/15 px-1.5 py-0.5 font-label-xs text-label-xs text-primary">
                      fee {feePercentLabel(coinFeeBps(elapsed))}
                    </span>
                  ) : (
                    <span className="rounded bg-surface-container-high px-1.5 py-0.5 font-label-xs text-label-xs text-on-surface-variant">
                      plain
                    </span>
                  )}
                </span>
              </div>
              <span className="shrink-0 font-mono-sm text-mono-sm text-on-surface-variant">{formatAge(coin.poolCreatedAt, now)}</span>
            </li>
          );
        })}
      </ul>
    </section>
  );
}

function CoinCard({ coin, now }: { coin: Coin; now: number }) {
  const elapsed = Math.max(0, Math.floor((now - coin.poolCreatedAt) / 1000));
  const stage = displayStage(coin);
  const pct = Math.min(100, coin.graduationProgressBps / 100);
  return (
    <Link
      href={`/coin/${coin.id}`}
      className="coin-card flex h-full flex-col justify-between gap-4 rounded-xl bg-surface-container p-4 shadow-sm hover:bg-surface-container-high md:gap-5 md:bg-surface-container-low md:p-5 md:hover:bg-surface-container"
    >
      <span className="flex flex-col gap-4">
        <span className="flex items-start justify-between gap-3">
          <span className="flex min-w-0 items-center gap-3">
            <CoinMark seed={coin.symbol} size={40} />
            <span className="flex min-w-0 flex-col">
              <span className="flex items-baseline gap-2">
                <span className="truncate font-headline-sm text-headline-sm text-on-surface">{coin.name}</span>
                <span className="font-mono-sm text-mono-sm text-on-surface-variant">{coin.symbol}</span>
              </span>
              <span
                className={`font-body-sm text-body-sm ${
                  stage === "graduated" ? "text-secondary" : stage === "about_to_graduate" ? "text-primary" : "text-on-surface-variant"
                }`}
              >
                {STAGE_LABEL[stage]}
              </span>
            </span>
          </span>
          {coin.mode === "no-jeet" ? (
            <span className="shrink-0 rounded-lg bg-primary-container/15 px-2 py-0.5 font-label-xs text-label-xs text-primary">No-jeet</span>
          ) : (
            <span className="shrink-0 rounded-lg bg-surface-container-high px-2 py-0.5 font-label-xs text-label-xs text-on-surface-variant">
              Plain
            </span>
          )}
        </span>
        <span className="flex items-center gap-3">
          <span
            className="h-1.5 min-w-0 flex-1 overflow-hidden rounded-full bg-surface-container-highest"
            role="meter"
            aria-label="Progress toward graduated"
            aria-valuemin={0}
            aria-valuemax={10000}
            aria-valuenow={coin.graduationProgressBps}
          >
            <span className={`block h-full rounded-full ${stage === "graduated" ? "bg-secondary" : "bg-primary-container"}`} style={{ width: `${pct}%` }} />
          </span>
          <span className={`shrink-0 font-mono-sm text-mono-sm tabular-nums ${stage === "graduated" ? "text-secondary" : "text-on-surface-variant"}`}>
            {pct.toFixed(pct >= 10 ? 0 : 1)}%
          </span>
        </span>
      </span>
      <span className="flex flex-col gap-4">
        <span className="grid grid-cols-2 gap-3">
          <span className="flex flex-col gap-0.5">
            <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Price</span>
            <Usd hype={coin.priceHype} className="font-mono-md text-mono-md text-on-surface" />
            <span className="font-mono-sm text-mono-sm text-on-surface-variant">{formatHype(coin.priceHype)} HYPE</span>
          </span>
          <span className="flex flex-col gap-0.5">
            <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Market cap</span>
            <Usd hype={coin.marketCapHype} className="font-mono-md text-mono-md text-on-surface" />
            <span className="font-mono-sm text-mono-sm text-on-surface-variant">{formatHype(coin.marketCapHype, 2)} HYPE</span>
          </span>
        </span>
        <span className="-mx-4 -mb-4 flex items-center justify-between rounded-b-xl bg-surface-container/40 px-4 py-3 md:-mx-5 md:-mb-5 md:px-5">
          <span className="font-mono-sm text-mono-sm text-on-surface-variant">{formatAge(coin.poolCreatedAt, now)}</span>
          {coin.mode === "no-jeet" ? (
            <span className="font-mono-sm text-mono-sm tabular-nums text-primary">Fee {feePercentLabel(coinFeeBps(elapsed))}</span>
          ) : (
            <span className="font-mono-sm text-mono-sm text-on-surface-variant">No coin fee</span>
          )}
        </span>
      </span>
    </Link>
  );
}
