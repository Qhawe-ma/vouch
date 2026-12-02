"use client";

import { addresses, contractsDeployed } from "@shared/addresses";
import { launchFactoryAbi } from "@shared/abis";
import {
  CHAIN_ID,
  HYPE_USD_REFERENCE,
  LAUNCH_FEE_CAP_HYPE,
  LAUNCH_FEE_HYPE,
  LAUNCH_MODE_NO_JEET,
  LAUNCH_MODE_PLAIN,
  MAX_NAME_BYTES,
  MAX_SYMBOL_BYTES,
  OPENING_FDV_HYPE,
  TOKEN_SUPPLY,
} from "@shared/constants";
import { coinFeeBps, feePercentLabel } from "@shared/fee";
import { useMemo, useState } from "react";
import { Icon } from "@/components/Icon";
import { Usd } from "@/components/Usd";
import type { Abi } from "viem";
import { formatEther, parseEther } from "viem";
import { useChainId, useConnection, useReadContract, useWriteContract } from "wagmi";

type Mode = "plain" | "no-jeet";

const checkpoints = [0, 1, 6, 12, 24];

export function LaunchForm() {
  const { address } = useConnection();
  const chainId = useChainId();
  const { writeContractAsync, isPending } = useWriteContract();
  const liveFee = useReadContract({
    address: addresses.launchFactory,
    abi: launchFactoryAbi as Abi,
    functionName: "launchFee",
    query: { enabled: contractsDeployed() },
  });
  const feeWei = (typeof liveFee.data === "bigint" ? liveFee.data : null) ?? parseEther(String(LAUNCH_FEE_HYPE));
  const feeIsLive = typeof liveFee.data === "bigint";
  const [name, setName] = useState("");
  const [symbol, setSymbol] = useState("");
  const [mode, setMode] = useState<Mode>("no-jeet");
  const [optionalOpen, setOptionalOpen] = useState(false);
  const [fileName, setFileName] = useState<string | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [imageError, setImageError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [attempted, setAttempted] = useState(false);

  const feeRows = useMemo(
    () => checkpoints.map((hours) => ({ hours, bps: coinFeeBps(hours * 3600) })),
    [],
  );

  const nameBytes = new TextEncoder().encode(name).length;
  const symbolBytes = new TextEncoder().encode(symbol).length;
  const nameOk = nameBytes > 0 && nameBytes <= MAX_NAME_BYTES;
  const symbolOk = symbolBytes > 0 && symbolBytes <= MAX_SYMBOL_BYTES;
  const imageOk = Boolean(preview);

  function onFile(file: File | null) {
    setImageError(null);
    setPreview((current) => {
      if (current) URL.revokeObjectURL(current);
      return null;
    });
    setFileName(null);
    if (!file) return;
    if (!file.type.startsWith("image/")) {
      setImageError("Use an image file.");
      return;
    }
    if (file.size > 8 * 1024 * 1024) {
      setImageError("This preview stops at 8 MB so the page stays usable. The protocol limit is not set.");
      return;
    }
    setFileName(file.name);
    setPreview(URL.createObjectURL(file));
  }

  async function submit() {
    setAttempted(true);
    if (!nameOk || !symbolOk || !imageOk) {
      setNotice(null);
      return;
    }
    if (!address) {
      setNotice("Connect a wallet on Elysium. The launch transaction has to be signed there.");
      return;
    }
    if (chainId !== CHAIN_ID) {
      setNotice("Switch the wallet to Elysium, chain 99901.");
      return;
    }
    const salt = randomSalt();
    const launchMode = mode === "no-jeet" ? LAUNCH_MODE_NO_JEET : LAUNCH_MODE_PLAIN;
    if (!contractsDeployed()) {
      setNotice(
        `Ready: launch(name, symbol, "", ${salt}, 0, ${launchMode === LAUNCH_MODE_NO_JEET ? "NoJeet" : "Plain"}) with value ${formatEther(feeWei)} HYPE. The metadata URI is empty until pinning exists. firstBuyMinOut is 0. The factory address is still the zero placeholder, so nothing was sent.`,
      );
      return;
    }
    try {
      await writeContractAsync({
        address: addresses.launchFactory,
        abi: launchFactoryAbi as Abi,
        functionName: "launch",
        args: [name, symbol, "", salt, 0n, launchMode],
        value: feeWei,
        chainId: CHAIN_ID,
      });
    } catch (error) {
      setNotice(error instanceof Error ? error.message : "The wallet rejected the launch.");
    }
  }

  function randomSalt(): `0x${string}` {
    const bytes = new Uint8Array(32);
    crypto.getRandomValues(bytes);
    return `0x${[...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("")}`;
  }

  return (
    <div className="mx-auto flex w-full max-w-3xl flex-col gap-space-xl">
      <div className="flex flex-col gap-1.5">
        <div className="flex items-center gap-space-sm">
          <span className="font-label-xs text-label-xs uppercase tracking-wider text-primary">Kinetiq Elysium</span>
          <span className="font-label-xs text-label-xs text-on-surface-variant">/</span>
          <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Pool deployment</span>
        </div>
        <h1 className="font-headline-lg-mobile text-headline-lg-mobile text-on-surface md:font-headline-lg md:text-headline-lg">
          Launch a coin
        </h1>
        <p className="font-body-md text-body-md text-on-surface-variant">
          Deploy a new pool on Elysium. Fixed <span className="font-mono-sm text-mono-sm text-on-surface">{TOKEN_SUPPLY.toLocaleString("en-US")}</span> supply, minted once. The pool opens with no HYPE, near a {OPENING_FDV_HYPE} HYPE fully diluted value.
        </p>
      </div>

      <form
        className="flex flex-col gap-5 rounded-xl bg-surface-container p-5 shadow-md md:gap-space-lg md:p-6"
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        <div className="flex flex-col gap-space-sm">
          <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Token icon</span>
          <label className="flex cursor-pointer items-center gap-space-md rounded-xl bg-surface-container-lowest p-4 hover:bg-surface-container-low">
            {preview ? (
              // Blob previews cannot go through next/image.
              // eslint-disable-next-line @next/next/no-img-element
              <img src={preview} alt="" className="h-16 w-16 rounded-lg object-cover" />
            ) : (
              <span className="flex h-16 w-16 items-center justify-center rounded-lg bg-surface-container-high text-on-surface-variant">
                <Icon name="add_photo_alternate" />
              </span>
            )}
            <span className="min-w-0 flex-1">
              <span className="flex items-center gap-space-sm">
                <span className="font-body-md text-body-md font-medium text-on-surface">{fileName ?? "Upload token icon"}</span>
                <span className="rounded bg-surface-container-high px-2 py-0.5 font-label-xs text-label-xs text-on-surface-variant">Required</span>
              </span>
              <span className="mt-1 block font-body-sm text-body-sm text-on-surface-variant">
                Kept in this browser. Pinning a metadata URI is not built, so launch sends an empty URI.
              </span>
            </span>
            <span className="hidden shrink-0 rounded-lg bg-surface-container-high px-3 py-1.5 font-body-sm text-body-sm font-medium text-on-surface sm:inline">
              Browse
            </span>
            <input type="file" accept="image/*" className="sr-only" onChange={(event) => onFile(event.target.files?.[0] ?? null)} />
          </label>
          {imageError && <p className="font-body-sm text-body-sm text-error">{imageError}</p>}
          {attempted && !imageOk && !imageError && <p className="font-body-sm text-body-sm text-error">Add an image.</p>}
        </div>

        <div className="grid grid-cols-1 gap-space-md sm:grid-cols-2">
          <label className="flex flex-col gap-space-sm">
            <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Coin name</span>
            <input
              value={name}
              onChange={(event) => setName(event.target.value)}
              placeholder="e.g. Keel"
              autoComplete="off"
              className="h-11 w-full rounded-xl bg-surface-container-lowest px-4 font-body-md text-body-md text-on-surface outline-none placeholder:text-on-surface-variant/50 focus:bg-surface-container-low"
            />
            <span className="font-body-sm text-body-sm text-on-surface-variant">
              {nameBytes}/{MAX_NAME_BYTES} bytes
            </span>
            {attempted && !nameOk && <span className="font-body-sm text-body-sm text-error">Name must be 1 to {MAX_NAME_BYTES} bytes.</span>}
          </label>
          <label className="flex flex-col gap-space-sm">
            <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Ticker symbol</span>
            <span className="relative flex items-center">
              <span className="absolute left-4 font-mono-md text-mono-md text-on-surface-variant">$</span>
              <input
                value={symbol}
                onChange={(event) => setSymbol(event.target.value.toUpperCase())}
                placeholder="KEL"
                autoComplete="off"
                className="h-11 w-full rounded-xl bg-surface-container-lowest pr-4 pl-8 font-mono-md text-mono-md text-on-surface uppercase outline-none placeholder:text-on-surface-variant/50 focus:bg-surface-container-low"
              />
            </span>
            <span className="font-body-sm text-body-sm text-on-surface-variant">
              {symbolBytes}/{MAX_SYMBOL_BYTES} bytes
            </span>
            {attempted && !symbolOk && (
              <span className="font-body-sm text-body-sm text-error">Symbol must be 1 to {MAX_SYMBOL_BYTES} bytes.</span>
            )}
          </label>
        </div>

        <div className="flex flex-col gap-space-sm">
          <button type="button" className="flex w-full items-center justify-between py-2 text-left" onClick={() => setOptionalOpen((open) => !open)}>
            <span className="flex items-center gap-space-sm">
              <Icon name="tune" className="text-[18px] text-primary" />
              <span className="font-body-md text-body-md font-medium text-on-surface">Description & social links</span>
              <span className="font-label-xs text-label-xs text-on-surface-variant">(Optional)</span>
            </span>
            <Icon name="expand_more" className={`text-[20px] text-on-surface-variant ${optionalOpen ? "rotate-180" : ""}`} />
          </button>
          {optionalOpen && (
            <div className="flex flex-col gap-space-md pt-2">
              <p className="font-body-sm text-body-sm text-on-surface-variant">
                Not sent with the launch. The metadata URI stays empty until pinning exists.
              </p>
              <label className="flex flex-col gap-space-sm">
                <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Description</span>
                <textarea rows={3} placeholder="Not written on chain." className="resize-none rounded-xl bg-surface-container-lowest p-4 font-body-md text-body-md outline-none" />
              </label>
              <div className="grid grid-cols-1 gap-space-md sm:grid-cols-3">
                {["X (Twitter)", "Telegram", "Website"].map((label) => (
                  <label key={label} className="flex flex-col gap-space-xs">
                    <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">{label}</span>
                    <input className="h-10 rounded-xl bg-surface-container-lowest px-3 font-body-sm text-body-sm outline-none" />
                  </label>
                ))}
              </div>
            </div>
          )}
        </div>

        <fieldset className="flex flex-col gap-space-sm">
          <div className="flex items-center justify-between">
            <legend className="font-label-xs text-label-xs uppercase text-on-surface-variant">Launch mode</legend>
            <span className="font-label-xs text-label-xs text-on-surface-variant">Immutable after deploy</span>
          </div>
          <div className="grid grid-cols-1 gap-space-md sm:grid-cols-2">
            <ModeCard
              selected={mode === "no-jeet"}
              title="No-jeet"
              badge="Recommended"
              onSelect={() => setMode("no-jeet")}
              body="Decaying coin fee starts at 50% and falls in a straight line to 1% over 24 hours from the pool's creation. Through Vouch that fee is locked to the buying wallet for 24 hours from that buy."
            />
            <ModeCard
              selected={mode === "plain"}
              title="Plain"
              onSelect={() => setMode("plain")}
              body="Buyers receive the coins from the swap. The only fee is 1% of the HYPE, paid to the treasury. Nothing is locked."
            />
          </div>
          {mode === "no-jeet" && (
            <table className="w-full text-left font-body-sm text-body-sm">
              <caption className="sr-only">Coin fee computed from the linear schedule</caption>
              <tbody>
                {feeRows.map((row) => (
                  <tr key={row.hours} className="border-t border-outline-variant/40">
                    <td className="py-1.5 text-on-surface-variant">{row.hours === 24 ? "24h and after" : `${row.hours}h`}</td>
                    <td className="py-1.5 text-right font-mono-sm text-mono-sm text-on-surface">{feePercentLabel(row.bps)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </fieldset>

        <div className="flex items-center justify-between rounded-xl bg-surface-container-lowest p-4">
          <div className="flex items-center gap-space-sm">
            <Icon name="receipt_long" className="text-[18px] text-on-surface-variant" />
            <span className="font-body-md text-body-md text-on-surface-variant">Launch fee</span>
          </div>
          <div className="flex items-center gap-space-sm font-mono-md text-mono-md">
            <Usd hype={Number(formatEther(feeWei))} className="text-on-surface" />
            <span className="text-on-surface-variant">({formatEther(feeWei)} HYPE)</span>
          </div>
        </div>
        <p className="font-body-sm text-body-sm text-on-surface-variant">
          {feeIsLive
            ? "Read from factory.launchFee()."
            : `${LAUNCH_FEE_HYPE} HYPE is the plan fallback, about $2 at $${HYPE_USD_REFERENCE} per HYPE. factory.launchFee() is used once that address is set.`}{" "}
          Cap {LAUNCH_FEE_CAP_HYPE} HYPE.
        </p>

        <button
          type="submit"
          disabled={isPending}
          className="flex h-12 w-full items-center justify-center gap-space-sm rounded-lg bg-primary-container font-body-md text-body-md font-semibold text-on-primary hover:bg-primary disabled:opacity-60"
        >
          <Icon name="rocket_launch" className="text-[20px]" />
          {isPending ? "Waiting for the wallet" : "Launch coin"}
        </button>
        {notice && <p className="font-body-sm text-body-sm leading-relaxed text-primary">{notice}</p>}
      </form>
    </div>
  );
}

function ModeCard({
  selected,
  title,
  badge,
  body,
  onSelect,
}: {
  selected: boolean;
  title: string;
  badge?: string;
  body: string;
  onSelect: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onSelect}
      className={`flex flex-col gap-space-md rounded-xl p-4 text-left ${
        selected ? "bg-surface-container-high shadow-sm" : "bg-surface-container-lowest hover:bg-surface-container-low"
      }`}
    >
      <span className="flex items-center justify-between">
        <span className="flex items-center gap-space-sm">
          <span className="font-headline-sm text-headline-sm text-on-surface">{title}</span>
          {badge && <span className="rounded bg-primary-container/20 px-2 py-0.5 font-label-xs text-label-xs text-primary">{badge}</span>}
        </span>
        <Icon name={selected ? "check_circle" : "radio_button_unchecked"} className={selected ? "text-[20px] text-primary" : "text-[20px] text-on-surface-variant/40"} />
      </span>
      <span className="font-body-sm text-body-sm text-on-surface-variant">{body}</span>
    </button>
  );
}
