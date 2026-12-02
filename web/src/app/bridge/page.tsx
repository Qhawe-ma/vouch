import type { Metadata } from "next";
import Link from "next/link";
import { Icon } from "@/components/Icon";

export const metadata: Metadata = {
  title: "Bridge",
};

export default function Page() {
  return (
    <div className="flex w-full items-center justify-center py-6 md:py-12">
      <div className="mx-auto flex w-full max-w-xl flex-col items-center rounded-2xl border border-outline-variant bg-surface-container-low p-6 text-center shadow-xl md:p-8">
        <svg className="mb-6 h-20 w-60" viewBox="0 0 240 80" fill="none" aria-hidden="true">
          <rect x="16" y="24" width="32" height="32" rx="8" className="fill-surface-container stroke-outline-variant" strokeWidth="1.5" />
          <circle cx="32" cy="40" r="5" className="fill-outline-variant" />
          <path d="M56 40H184" className="stroke-outline-variant" strokeDasharray="4 4" strokeWidth="1.5" />
          <path d="M72 40C72 22 168 22 168 40" className="stroke-primary-container" strokeLinecap="round" strokeWidth="1.5" />
          <circle cx="120" cy="26.5" r="3.5" className="fill-primary-container" />
          <rect x="192" y="24" width="32" height="32" rx="8" className="fill-surface-container stroke-primary-container" strokeWidth="1.5" />
          <circle cx="208" cy="40" r="5" className="fill-primary-container" />
        </svg>
        <div className="mb-4 inline-flex items-center gap-2 rounded-lg border border-primary-container/30 bg-surface-container-high px-3 py-1">
          <span className="h-1.5 w-1.5 rounded-full bg-primary-container" />
          <span className="font-label-xs text-label-xs uppercase text-primary-container">Coming soon</span>
        </div>
        <h1 className="mb-3 font-headline-lg text-headline-lg text-on-surface">Elysium native bridge</h1>
        <p className="mb-4 max-w-md font-body-md text-body-md text-on-surface-variant">
          Move HYPE and supported assets onto Kinetiq Elysium directly inside Vouch.
        </p>
        <p className="mb-8 font-body-sm text-body-sm text-on-surface-variant">
          Nothing on this page moves funds. There is no route to choose.
        </p>
        <div className="mb-8 w-full select-none rounded-xl border border-outline-variant bg-surface-container p-5 text-left opacity-75">
          <div className="mb-3 flex items-center justify-between">
            <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Bridge preview</span>
            <span className="font-mono-sm text-mono-sm text-on-surface-variant">0.00% fee</span>
          </div>
          <div className="mb-2 rounded-lg border border-outline-variant bg-surface-container-low p-3.5">
            <div className="mb-2 flex items-center justify-between">
              <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">From</span>
              <span className="font-mono-sm text-mono-sm text-on-surface-variant">Balance: 0.00 HYPE</span>
            </div>
            <div className="flex items-center justify-between gap-3">
              <span className="inline-flex items-center gap-2 rounded-lg border border-outline-variant bg-surface-container-high px-2.5 py-1.5">
                <span className="h-2 w-2 rounded-full bg-outline" />
                <span className="font-body-md text-body-md text-on-surface">Arbitrum / Mainnet</span>
                <Icon name="expand_more" className="text-[16px] text-on-surface-variant" />
              </span>
              <span className="font-mono-md text-mono-md text-on-surface-variant">0.00</span>
            </div>
          </div>
          <div className="relative z-10 -my-3 flex justify-center">
            <div className="flex h-8 w-8 items-center justify-center rounded-lg border border-outline-variant bg-surface-container-high">
              <Icon name="arrow_downward" className="text-[18px] text-on-surface-variant" />
            </div>
          </div>
          <div className="mt-2 rounded-lg border border-outline-variant bg-surface-container-low p-3.5">
            <div className="mb-2 flex items-center justify-between">
              <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">To</span>
              <span className="font-mono-sm text-mono-sm text-primary-container">Chain ID: 99901</span>
            </div>
            <div className="flex items-center justify-between gap-3">
              <span className="inline-flex items-center gap-2 rounded-lg border border-outline-variant bg-surface-container-high px-2.5 py-1.5">
                <span className="h-2 w-2 rounded-full bg-secondary" />
                <span className="font-body-md text-body-md text-on-surface">Elysium 99901</span>
              </span>
              <span className="font-mono-md text-mono-md text-on-surface-variant">0.00</span>
            </div>
          </div>
        </div>
        <div className="flex w-full flex-col items-center justify-center gap-4 sm:flex-row">
          <Link href="/" className="inline-flex h-10 w-full items-center justify-center rounded-lg bg-primary-container px-6 font-body-md text-body-md font-semibold text-on-primary hover:bg-primary sm:w-auto">
            Back to coins
          </Link>
          <Link href="/how-it-works" className="inline-flex h-10 w-full items-center justify-center gap-1.5 rounded-lg border border-outline-variant bg-surface-container px-5 font-body-md text-body-md text-on-surface hover:bg-surface-container-high sm:w-auto">
            Read how it works
            <Icon name="arrow_forward" className="text-[16px] text-on-surface-variant" />
          </Link>
        </div>
      </div>
    </div>
  );
}
