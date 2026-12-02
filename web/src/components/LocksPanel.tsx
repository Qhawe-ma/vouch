"use client";

import { addresses, contractsDeployed } from "@shared/addresses";
import { launchHookAbi } from "@shared/abis";
import { LOCK_CAP } from "@shared/constants";
import { useState } from "react";
import type { Abi } from "viem";
import { useConnection, useWriteContract } from "wagmi";
import { useNow } from "@/app/providers";
import { walletLocksFromSample, type Coin } from "@/lib/data";
import { formatDuration, formatTokens } from "@/lib/format";

export function LocksPanel({ coin, embedded = false }: { coin: Coin; embedded?: boolean }) {
  const now = useNow();
  const { address } = useConnection();
  const { writeContractAsync, isPending } = useWriteContract();
  const [notice, setNotice] = useState<string | null>(null);
  const locks = walletLocksFromSample(coin, now);
  const deployed = contractsDeployed();

  async function claim() {
    if (!address) {
      setNotice("Connect the wallet that bought. hook.claim pays that wallet.");
      return;
    }
    if (!deployed) {
      setNotice(
        "Claim calls LaunchHook.claim(token) and pays every matured slice to this wallet. The hook address is still the zero placeholder, so nothing was sent.",
      );
      return;
    }
    try {
      await writeContractAsync({
        address: addresses.launchHook,
        abi: launchHookAbi as Abi,
        functionName: "claim",
        args: [coin.id],
        chainId: 99901,
      });
    } catch (error) {
      setNotice(error instanceof Error ? error.message : "The claim was rejected.");
    }
  }

  const next =
    locks.nextUnlockAt > now ? formatDuration(locks.nextUnlockAt - now) : locks.activeSlices === 0 ? "None" : "Ready";

  return (
    <section className={`flex flex-col gap-space-md ${embedded ? "" : "rounded-xl bg-surface-container p-4"}`} aria-labelledby="locks-heading">
      <h2 id="locks-heading" className={embedded ? "sr-only" : "font-headline-sm text-headline-sm"}>
        My locks
      </h2>
      <div className="flex items-start gap-space-sm rounded-lg bg-error-container/30 px-3 py-2.5 font-body-sm text-body-sm text-error">
        <span className="material-symbols-outlined shrink-0 text-[18px]">warning</span>
        <span>
          Selling or transferring before a slice unlocks forfeits all of this wallet&apos;s still-locked slices. Matured slices are kept. At most {LOCK_CAP} active slices.
        </span>
      </div>
      <div className="flex flex-col gap-space-md rounded-xl bg-surface-container-low p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-col gap-1">
          <span className="font-label-xs text-label-xs uppercase text-outline">Locked balance</span>
          <span className="font-mono-md text-mono-md tabular-nums text-on-surface">
            {formatTokens(locks.active)} {coin.symbol}
          </span>
          <span className="font-mono-sm text-mono-sm text-on-surface-variant">
            {locks.activeSlices === 0 ? "No active slices" : `Next unlock ${next}`}
          </span>
          <p className="font-body-sm text-body-sm text-on-surface-variant">
            {address
              ? "Sample summary in the shape of LaunchLens.getWalletLocks. Totals, not each slice. Not live until the lens address is set."
              : "Sample summary of getWalletLocks. Connect a wallet to claim once the hook is deployed."}
          </p>
        </div>
        <button
          type="button"
          disabled={locks.claimableNow === 0 || isPending}
          onClick={() => void claim()}
          className="h-10 shrink-0 rounded-lg bg-primary-container px-4 font-body-md text-body-md font-medium text-on-primary hover:bg-primary disabled:cursor-not-allowed disabled:bg-surface-container-high disabled:text-on-surface-variant"
        >
          {locks.claimableNow === 0 ? "Nothing to claim" : isPending ? "Claiming" : "Claim"}
        </button>
      </div>
      <dl className="grid grid-cols-2 gap-3 sm:grid-cols-3">
        <Item label="Claimable now" value={`${formatTokens(locks.claimableNow)} ${coin.symbol}`} />
        <Item label="Active slices" value={`${locks.activeSlices} of ${LOCK_CAP}`} />
        <Item
          label="Last unlock"
          value={locks.lastUnlockAt > now ? formatDuration(locks.lastUnlockAt - now) : locks.activeSlices === 0 ? "None" : "Ready"}
        />
      </dl>
      {notice && <p className="font-body-sm text-body-sm text-primary">{notice}</p>}
    </section>
  );
}

function Item({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-lg bg-surface-container-low px-3 py-2">
      <dt className="font-label-xs text-label-xs uppercase text-outline">{label}</dt>
      <dd className="mt-1 font-mono-sm text-mono-sm text-on-surface">{value}</dd>
    </div>
  );
}
