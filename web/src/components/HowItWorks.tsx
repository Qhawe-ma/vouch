"use client";

import { useState } from "react";
import Link from "next/link";
import { HYPE_USD_REFERENCE, LAUNCH_FEE_CAP_HYPE, LAUNCH_FEE_HYPE, LOCK_CAP, TOKEN_SUPPLY } from "@shared/constants";
import { coinFeeBps, feePercentLabel } from "@shared/fee";
import { Icon } from "@/components/Icon";

const faqs = [
  {
    q: "What happens at 16.8× graduation?",
    a: "Graduated is a label at about 16.8× the opening price. Nothing moves, the fee does not change, and trading stays in the same pool. The contracts do not define a stage called About to graduate. The sample list uses that label by hand.",
  },
  {
    q: "How do locks work?",
    a: `On a No-jeet buy through Vouch, that buy’s coin fee is locked to the buying wallet for 24 hours from that buy, not from the pool’s creation. A wallet can hold ${LOCK_CAP} active slices. Another buy after that folds into the newest slice and takes the later unlock time. Claim pays every slice that has matured. Selling or transferring any amount before a slice unlocks forfeits all of that wallet’s still-locked slices. Matured slices are kept.`,
  },
  {
    q: "Why does a 50% opening fee trigger honeypot scanners?",
    a: "A 50% opening buy fee can be flagged as a honeypot by other trading apps. The fee here is the decaying coin fee, and it only applies in this pool. It does not follow the coin into a pool someone else creates later.",
  },
  {
    q: "What happens if I use an aggregator?",
    a: "Only a buy sent through Vouch’s router, from your own wallet, locks the coin fee. A trade that skips the router still pays the coin fee. In the first 24 hours that fee is forfeited at once. An aggregator that buys and then forwards the coins becomes the buyer, and the forward forfeits the lock.",
  },
];

export function HowItWorks() {
  const [hours, setHours] = useState(0);
  const bps = coinFeeBps(hours * 3600);
  const [open, setOpen] = useState<number | null>(0);

  return (
    <div className="flex flex-col">
      <section className="flex flex-col justify-between gap-space-lg pb-space-xl lg:flex-row lg:items-end">
        <div className="flex max-w-2xl flex-col gap-space-sm">
          <div className="flex items-center gap-space-sm">
            <span className="rounded-lg bg-surface-container-high px-2.5 py-1 font-label-xs text-label-xs uppercase tracking-wider text-primary">
              Protocol mechanics
            </span>
            <span className="font-mono-sm text-mono-sm text-on-surface-variant">Elysium 99901</span>
          </div>
          <h1 className="font-headline-lg text-headline-lg text-on-surface">How Vouch works</h1>
          <p className="font-body-md text-body-md text-on-surface-variant">
            Coins on Elysium, with an optional No-jeet coin fee. No migration. Nothing here is deployed, and the contracts have had an internal review only. They are not professionally audited.
          </p>
        </div>
        <div className="flex shrink-0 items-center gap-space-sm">
          <Link href="/launch" className="inline-flex h-10 items-center gap-2 rounded-lg bg-primary-container px-5 font-body-md text-body-md font-medium text-on-primary hover:bg-primary">
            <Icon name="rocket_launch" className="text-[18px]" />
            Launch a coin
          </Link>
          <Link href="/" className="inline-flex h-10 items-center rounded-lg bg-surface-container-high px-5 font-body-md text-body-md font-medium text-on-surface hover:bg-surface-variant">
            Explore pools
          </Link>
        </div>
      </section>

      <section className="grid grid-cols-1 gap-space-md pb-space-xl md:grid-cols-3">
        <Step
          n="01 · Launch in one transaction"
          icon="bolt"
          body={`The whole ${TOKEN_SUPPLY.toLocaleString("en-US")} supply is minted once, into the pool. Choose Plain or No-jeet. The launch fee is ${LAUNCH_FEE_HYPE} HYPE in the plan, about $2, and never above ${LAUNCH_FEE_CAP_HYPE} HYPE.`}
          leftLabel="Total supply"
          leftValue={TOKEN_SUPPLY.toLocaleString("en-US")}
          rightLabel="Deploy cost"
          rightValue={`~$${(LAUNCH_FEE_HYPE * HYPE_USD_REFERENCE).toFixed(2)}`}
        />
        <Step
          n="02 · Trade in the same pool"
          icon="swap_horiz"
          body="Every coin trades in the pool it was created in. Graduated is a label at about 16.8× the opening price. Liquidity never migrates."
          leftLabel="Graduation"
          leftValue="~16.8×"
          rightLabel="Migration"
          rightValue="None"
        />
        <Step
          n="03 · No-jeet lock"
          icon="lock_clock"
          body="On a No-jeet buy through Vouch, the coin fee is locked to that wallet for 24 hours from the buy. Selling or transferring early forfeits still-locked coins."
          leftLabel="Unlock"
          leftValue="24h from the buy"
          rightLabel="Early exit"
          rightValue="Forfeited"
        />
      </section>

      <section className="mb-space-xl rounded-xl bg-surface-container p-space-lg shadow-md lg:p-space-xl">
        <div className="grid grid-cols-1 items-center gap-space-xl lg:grid-cols-12">
          <div className="flex flex-col gap-space-md lg:col-span-7">
            <div className="flex flex-wrap items-center justify-between gap-space-sm">
              <div className="flex items-center gap-space-sm">
                <h2 className="font-headline-md text-headline-md text-on-surface">No-jeet fee decay</h2>
                <span className="rounded-lg bg-surface-container-high px-2 py-0.5 font-label-xs text-label-xs text-primary">Linear 24h</span>
              </div>
              <div className="flex items-center gap-space-md rounded-lg bg-surface-container-low px-3 py-1.5">
                <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">
                  Elapsed <strong className="font-mono-sm text-mono-sm text-on-surface">{hours.toFixed(1)}h</strong>
                </span>
                <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">
                  Coin fee <strong className="font-mono-sm text-mono-sm text-primary">{feePercentLabel(bps)}</strong>
                </span>
              </div>
            </div>
            <DecayChart hours={hours} />
            <label className="mt-space-sm flex items-center gap-space-md px-2">
              <span className="shrink-0 font-label-xs text-label-xs uppercase text-on-surface-variant">Simulate time</span>
              <input
                type="range"
                min={0}
                max={36}
                step={0.5}
                value={hours}
                onChange={(event) => setHours(Number(event.target.value))}
                className="w-full accent-primary"
              />
            </label>
          </div>
          <div className="flex flex-col gap-space-lg lg:col-span-5">
            <div className="flex flex-col gap-space-sm">
              <span className="font-label-xs text-label-xs uppercase tracking-wider text-primary">On-chain calculation</span>
              <p className="font-body-md text-body-md text-on-surface-variant">
                The coin fee is worked out once per block, in whole basis points, from the pool’s creation. After 24 hours it stays at 1%. It never drops below 1%.
              </p>
            </div>
            <div className="flex flex-col gap-space-xs rounded-xl bg-surface-container-low p-space-md">
              <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Fee formula (basis points)</span>
              <code className="break-all font-mono-sm text-mono-sm text-primary">fee_bps = 5000 - 4900 * elapsed / 86400</code>
            </div>
            <div className="flex items-start gap-space-md rounded-xl bg-surface-container-low p-space-md">
              <div className="mt-0.5 flex h-8 w-8 shrink-0 items-center justify-center rounded-lg bg-surface-container-high text-secondary">
                <Icon name="account_balance" className="text-[18px]" />
              </div>
              <div className="flex flex-col gap-1">
                <span className="font-body-md text-body-md font-medium text-on-surface">Separate 1% HYPE treasury fee</span>
                <p className="font-body-sm text-body-sm text-on-surface-variant">
                  Every swap also pays a fee in HYPE, to the treasury. It starts at 1% and can only be lowered. Creators do not take a share. It is independent of the No-jeet lock and applies to Plain and No-jeet pools.
                </p>
              </div>
            </div>
          </div>
        </div>
      </section>

      <section className="flex flex-col gap-space-lg">
        <div className="flex flex-col gap-space-xs">
          <span className="font-label-xs text-label-xs uppercase tracking-wider text-primary">Questions</span>
          <h2 className="font-headline-md text-headline-md text-on-surface">Mechanics</h2>
        </div>
        <div className="grid grid-cols-1 gap-space-md md:grid-cols-2">
          {faqs.map((item, index) => {
            const expanded = open === index;
            return (
              <div key={item.q} className="flex flex-col gap-space-sm rounded-xl bg-surface-container p-space-lg">
                <button
                  type="button"
                  aria-expanded={expanded}
                  onClick={() => setOpen(expanded ? null : index)}
                  className="flex w-full items-center justify-between gap-space-md text-left"
                >
                  <span className="font-headline-sm text-headline-sm text-on-surface">{item.q}</span>
                  <Icon name="expand_more" className={`text-primary ${expanded ? "rotate-180" : ""}`} />
                </button>
                {expanded && <p className="font-body-md text-body-md text-on-surface-variant">{item.a}</p>}
              </div>
            );
          })}
        </div>
      </section>
    </div>
  );
}

function Step({
  n,
  icon,
  body,
  leftLabel,
  leftValue,
  rightLabel,
  rightValue,
}: {
  n: string;
  icon: string;
  body: string;
  leftLabel: string;
  leftValue: string;
  rightLabel: string;
  rightValue: string;
}) {
  return (
    <div className="flex flex-col justify-between gap-space-lg rounded-xl bg-surface-container p-space-lg shadow-sm">
      <div className="flex flex-col gap-space-md">
        <div className="flex items-center justify-between">
          <span className="font-mono-sm text-mono-sm text-primary">{n}</span>
          <span className="flex h-9 w-9 items-center justify-center rounded-lg bg-surface-container-high text-primary">
            <Icon name={icon} className="text-[20px]" />
          </span>
        </div>
        <p className="font-body-md text-body-md text-on-surface-variant">{body}</p>
      </div>
      <div className="flex items-center justify-between rounded-lg bg-surface-container-low p-space-md">
        <div className="flex flex-col">
          <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">{leftLabel}</span>
          <span className="font-mono-md text-mono-md text-on-surface">{leftValue}</span>
        </div>
        <div className="flex flex-col items-end">
          <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">{rightLabel}</span>
          <span className="font-mono-md text-mono-md text-secondary">{rightValue}</span>
        </div>
      </div>
    </div>
  );
}

function DecayChart({ hours }: { hours: number }) {
  const t = Math.min(hours, 24) / 24;
  const x = 56 + t * (429 - 56);
  const y = 24 + t * (188 - 24);
  const flatX = hours > 24 ? 429 + ((Math.min(hours, 36) - 24) / 12) * (616 - 429) : x;
  const markerX = hours > 24 ? flatX : x;
  const markerY = hours > 24 ? 188 : y;
  return (
    <div className="rounded-xl bg-surface-container-low p-space-md">
      <svg viewBox="0 0 640 240" className="h-auto w-full overflow-visible" aria-label="No-jeet fee decay curve">
        <line x1="56" x2="616" y1="24" y2="24" stroke="currentColor" className="text-surface-container-high" strokeDasharray="4 4" />
        <line x1="56" x2="616" y1="108" y2="108" stroke="currentColor" className="text-surface-container-high" strokeDasharray="4 4" />
        <line x1="56" x2="616" y1="188" y2="188" stroke="currentColor" className="text-surface-container-high" strokeDasharray="4 4" />
        <polygon points="56,24 429,188 616,188 616,192 56,192" className="text-primary/10" fill="currentColor" />
        <polyline points="56,24 429,188 616,188" fill="none" className="text-primary" stroke="currentColor" strokeWidth="3" strokeLinejoin="round" />
        <circle cx="56" cy="24" r="5" className="text-primary" fill="currentColor" />
        <circle cx="429" cy="188" r="5" className="text-secondary" fill="currentColor" />
        <line x1={markerX} x2={markerX} y1={markerY} y2="192" className="text-primary/50" stroke="currentColor" strokeDasharray="3 3" />
        <circle cx={markerX} cy={markerY} r="6" className="text-on-surface" fill="currentColor" />
        <text x="44" y="28" textAnchor="end" className="fill-on-surface-variant" fontSize="12">50%</text>
        <text x="44" y="112" textAnchor="end" className="fill-on-surface-variant" fontSize="12">25%</text>
        <text x="44" y="192" textAnchor="end" className="fill-primary" fontSize="12">1%</text>
        <text x="56" y="218" textAnchor="middle" className="fill-on-surface-variant" fontSize="12">0h</text>
        <text x="242" y="218" textAnchor="middle" className="fill-on-surface-variant" fontSize="12">12h</text>
        <text x="429" y="218" textAnchor="middle" className="fill-primary" fontSize="12">24h</text>
        <text x="616" y="218" textAnchor="middle" className="fill-on-surface-variant" fontSize="12">36h</text>
      </svg>
    </div>
  );
}
