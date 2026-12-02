"use client";

import { addresses, contractsDeployed } from "@shared/addresses";
import { launchRouterAbi, launchTokenAbi } from "@shared/abis";
import { CHAIN_ID, MAX_SWAP_FEE_PIPS } from "@shared/constants";
import { useEffect, useState } from "react";
import type { Abi, Address } from "viem";
import { formatUnits } from "viem";
import { useChainId, useConnection, useReadContract, useWriteContract } from "wagmi";
import { useNow } from "@/app/providers";
import { currentFee } from "@/components/FeeReadout";
import type { Coin } from "@/lib/data";
import { formatHype } from "@/lib/format";
import { illustrativeBuy, illustrativeSell, parseAmount, type BuyQuote, type SellQuote } from "@/lib/quote";
import { quoteExactInputSingle } from "@/lib/quoter";
import { Sheet } from "@/components/Sheet";

type Side = "buy" | "sell";

export function TradeTicket({ coin }: { coin: Coin }) {
  const now = useNow();
  const { address } = useConnection();
  const chainId = useChainId();
  const { writeContractAsync, isPending } = useWriteContract();
  const [side, setSide] = useState<Side>("buy");
  const [amount, setAmount] = useState("");
  const [slippage, setSlippage] = useState("");
  const [minutes, setMinutes] = useState("");
  const [notice, setNotice] = useState<string | null>(null);
  const [quotedOut, setQuotedOut] = useState<bigint | null>(null);
  const [confirming, setConfirming] = useState(false);
  const [sheet, setSheet] = useState(false);

  const fee = currentFee(coin.poolCreatedAt, now);
  const coinFeeBps = coin.mode === "no-jeet" ? fee.bps : 0;
  const lockFee = coin.mode === "no-jeet" && !fee.settled;
  const slippageNumber = Number(slippage);
  const minutesNumber = Number(minutes);
  const parsed = parseAmount(amount);
  const deployed = contractsDeployed();

  const allowance = useReadContract({
    address: coin.id as Address,
    abi: launchTokenAbi as Abi,
    functionName: "allowance",
    args: address ? [address, addresses.launchRouter] : undefined,
    query: { enabled: deployed && side === "sell" && Boolean(address) },
  });

  const buy = illustrativeBuy({
    hype: amount,
    priceHype: coin.priceHype,
    slippagePct: Number.isFinite(slippageNumber) ? slippageNumber : Number.NaN,
    coinFeeBps,
    lockFee,
  });
  const sell = illustrativeSell({
    tokens: amount,
    priceHype: coin.priceHype,
    slippagePct: Number.isFinite(slippageNumber) ? slippageNumber : Number.NaN,
  });

  useEffect(() => {
    let cancel = false;
    setQuotedOut(null);
    if (!deployed || coin.sample || !parsed || parsed === 0n) return;
    quoteExactInputSingle({
      token: coin.id as Address,
      zeroForOne: side === "buy",
      exactAmount: parsed,
    }).then((out) => {
      if (!cancel) setQuotedOut(out);
    });
    return () => {
      cancel = true;
    };
  }, [deployed, coin.sample, coin.id, parsed, side]);

  const slippageSet = slippage.trim() !== "" && Number.isFinite(slippageNumber) && slippageNumber >= 0 && slippageNumber < 100;
  const deadlineSet = minutes.trim() !== "" && Number.isFinite(minutesNumber) && minutesNumber > 0;
  const amountSet = parsed !== null && parsed > 0n;
  const onElysium = chainId === CHAIN_ID;
  const needsApproval =
    side === "sell" && deployed && amountSet && address
      ? ((allowance.data as bigint | undefined) ?? 0n) < (parsed ?? 0n)
      : false;

  function requestConfirm() {
    if (!amountSet || !slippageSet || !deadlineSet) {
      setNotice("Enter an amount, a slippage percent, and a deadline in minutes.");
      return;
    }
    setNotice(null);
    setConfirming(true);
  }

  async function submit() {
    if (!address) {
      setNotice("Connect a wallet on Elysium. The swap is signed there.");
      return;
    }
    if (!onElysium) {
      setNotice("Switch the wallet to Elysium, chain 99901.");
      return;
    }
    if (!amountSet || !slippageSet || !deadlineSet || !parsed) {
      setNotice("Enter an amount, a slippage percent, and a deadline in minutes.");
      return;
    }
    const deadline = BigInt(Math.floor(now / 1000) + Math.floor(minutesNumber * 60));
    const minOut = side === "buy" ? (buy?.minimumToWallet ?? 0n) : (sell?.minimumHype ?? 0n);
    const quotedMin = quotedOut === null ? minOut : applyQuotedMin(quotedOut, slippageNumber);

    if (!deployed) {
      if (side === "buy") {
        setNotice(
          `Ready: LaunchRouter.buyExactIn(token, ${quotedMin.toString()}, ${deadline.toString()}) with value ${formatUnits(parsed, 18)} HYPE. The router address is still the zero placeholder, so nothing was sent.`,
        );
      } else {
        setNotice(
          `A sell first approves the router, then calls LaunchRouter.sellExactIn(token, ${parsed.toString()}, ${quotedMin.toString()}, ${deadline.toString()}). The router address is still the zero placeholder, so nothing was sent.`,
        );
      }
      return;
    }

    try {
      if (side === "sell" && needsApproval) {
        await writeContractAsync({
          address: coin.id as Address,
          abi: launchTokenAbi as Abi,
          functionName: "approve",
          args: [addresses.launchRouter, parsed],
          chainId: CHAIN_ID,
        });
        setNotice("Approval sent. Submit the sell once it confirms.");
        return;
      }
      if (side === "buy") {
        await writeContractAsync({
          address: addresses.launchRouter,
          abi: launchRouterAbi as Abi,
          functionName: "buyExactIn",
          args: [coin.id, quotedMin, deadline],
          value: parsed,
          chainId: CHAIN_ID,
        });
      } else {
        await writeContractAsync({
          address: addresses.launchRouter,
          abi: launchRouterAbi as Abi,
          functionName: "sellExactIn",
          args: [coin.id, parsed, quotedMin, deadline],
          chainId: CHAIN_ID,
        });
      }
    } catch (error) {
      setNotice(error instanceof Error ? error.message : "The wallet rejected the transaction.");
    }
  }

  const feeLabel = `${MAX_SWAP_FEE_PIPS / 10_000}%`;

  return (
    <>
    <div className="fixed inset-x-0 bottom-0 z-30 flex gap-3 bg-surface/95 px-4 py-3 backdrop-blur-md lg:hidden">
      <button
        type="button"
        onClick={() => {
          setSide("buy");
          setSheet(true);
        }}
        className="h-11 flex-1 rounded-lg bg-primary-container font-body-md text-body-md font-semibold text-on-primary"
      >
        Buy {coin.symbol}
      </button>
      <button
        type="button"
        onClick={() => {
          setSide("sell");
          setSheet(true);
        }}
        className="h-11 flex-1 rounded-lg bg-surface-container-high font-body-md text-body-md font-semibold text-on-surface"
      >
        Sell {coin.symbol}
      </button>
    </div>
    {sheet && (
      <button type="button" aria-label="Close trade" className="fixed inset-0 z-40 bg-surface-container-lowest/80 backdrop-blur-sm lg:hidden" onClick={() => setSheet(false)} />
    )}
    <section
      className={`${sheet ? "fixed inset-x-0 bottom-0 z-50 max-h-[90vh] overflow-auto rounded-t-2xl" : "hidden"} flex flex-col gap-space-md bg-surface-container p-5 shadow-md lg:sticky lg:top-24 lg:flex lg:rounded-xl lg:p-space-lg`}
      aria-labelledby="trade-heading"
    >
      <div className="flex items-center justify-between">
        <h2 id="trade-heading" className="font-headline-sm text-headline-sm text-on-surface">
          Trade
        </h2>
        <div className="flex items-center gap-2">
          <p className="font-mono-sm text-mono-sm text-on-surface-variant">Exact in · native HYPE</p>
          <button type="button" className="lg:hidden" aria-label="Close" onClick={() => setSheet(false)}>
            <span className="material-symbols-outlined text-[18px] text-on-surface-variant">close</span>
          </button>
        </div>
      </div>
      <div className="grid grid-cols-2 gap-space-xs rounded-xl bg-surface-container-low p-1" role="tablist" aria-label="Buy or sell">
        {(["buy", "sell"] as const).map((item) => (
          <button
            key={item}
            type="button"
            role="tab"
            aria-selected={side === item}
            onClick={() => {
              setSide(item);
              setNotice(null);
            }}
            className={`rounded-lg py-2 font-body-md text-body-md font-medium capitalize ${
              side === item
                ? item === "buy"
                  ? "bg-secondary-container text-on-secondary-container"
                  : "bg-surface-container-high text-on-surface"
                : "text-on-surface-variant hover:text-on-surface"
            }`}
          >
            {item}
          </button>
        ))}
      </div>
      <form
        className="flex flex-col gap-space-md"
        onSubmit={(event) => {
          event.preventDefault();
          requestConfirm();
        }}
      >
        <Field label={side === "buy" ? "You pay" : "You sell"} hint={side === "buy" ? "HYPE" : coin.symbol}>
          <input
            inputMode="decimal"
            value={amount}
            onChange={(event) => setAmount(event.target.value)}
            placeholder="0"
            className="w-full bg-transparent font-mono-lg text-mono-lg text-on-surface outline-none placeholder:text-outline"
            aria-label={side === "buy" ? "HYPE to pay" : `${coin.symbol} to sell`}
          />
        </Field>
        <div className="grid grid-cols-2 gap-2">
          <Field label="Slippage" hint="%">
            <input
              inputMode="decimal"
              value={slippage}
              onChange={(event) => setSlippage(event.target.value)}
              className="w-full bg-transparent font-mono-md text-mono-md text-on-surface outline-none"
              aria-label="Slippage percent"
            />
          </Field>
          <Field label="Deadline" hint="min">
            <input
              inputMode="numeric"
              value={minutes}
              onChange={(event) => setMinutes(event.target.value)}
              className="w-full bg-transparent font-mono-md text-mono-md text-on-surface outline-none"
              aria-label="Deadline in minutes"
            />
          </Field>
        </div>
        <p className="font-body-sm text-body-sm text-on-surface-variant">
          Slippage and deadline have no default. Set both. The router reverts after the deadline.
        </p>

        <Quote
          side={side}
          coin={coin}
          buy={buy}
          sell={sell}
          slippageSet={slippageSet}
          quotedOut={quotedOut}
          lockFee={lockFee}
          settled={fee.settled}
          feeLabel={feeLabel}
          slippagePct={Number.isFinite(slippageNumber) ? slippageNumber : 0}
        />

        {coin.mode === "no-jeet" && side === "sell" && (
          <p className="rounded-lg bg-error-container/30 px-3 py-2 font-body-sm text-body-sm text-error">
            Selling or transferring any of this coin before a slice unlocks forfeits all of this wallet&apos;s still-locked slices.
          </p>
        )}

        <button type="submit" disabled={isPending} className="h-11 w-full rounded-lg bg-primary-container font-body-md text-body-md font-semibold text-on-primary hover:bg-primary disabled:opacity-60">
          {isPending
            ? "Waiting for the wallet"
            : side === "buy"
              ? `Buy ${coin.symbol}`
              : needsApproval
                ? "Approve router"
                : `Sell ${coin.symbol}`}
        </button>
        <p className="font-body-sm text-body-sm leading-relaxed text-on-surface-variant">
          {side === "buy"
            ? `buyExactIn spends the HYPE you send. ${feeLabel} of that gross amount is taken before the swap. The rest buys coins.`
            : `sellExactIn pulls the coins with transferFrom, so the router must be approved. ${feeLabel} of the HYPE the pool outputs is kept. A sell can use fewer coins if it would pass the opening price.`}
          {" "}Call this router from your own wallet. An aggregator that forwards the coins can forfeit a lock.
        </p>
        {notice && <p className="font-body-sm text-body-sm leading-relaxed text-primary">{notice}</p>}
      </form>
      <Sheet
        open={confirming}
        title={side === "buy" ? `Confirm buy` : `Confirm sell`}
        onClose={() => setConfirming(false)}
      >
        <p className="text-sm leading-relaxed text-ink-soft">
          {side === "buy" ? "buyExactIn" : "sellExactIn"} on LaunchRouter. Slippage {slippage || "—"}%. Deadline {minutes || "—"} minutes.
          {side === "sell" ? " The router must be approved before the sell." : " The HYPE you confirm is the gross amount, fee included."}
        </p>
        <p className="num mt-3 text-lg">
          {amount || "0"} {side === "buy" ? "HYPE" : coin.symbol}
        </p>
        <button
          type="button"
          disabled={isPending}
          className="mt-4 h-11 w-full rounded-lg bg-primary-container font-body-md text-body-md font-semibold text-on-primary disabled:opacity-60"
          onClick={() => {
            setConfirming(false);
            void submit();
          }}
        >
          {isPending ? "Waiting" : side === "sell" && needsApproval ? "Approve, then sell" : "Confirm"}
        </button>
      </Sheet>
    </section>
    </>
  );
}

function applyQuotedMin(quoted: bigint, slippagePct: number): bigint {
  if (!Number.isFinite(slippagePct) || slippagePct <= 0) return quoted;
  const bps = Math.min(10_000, Math.round(slippagePct * 100));
  return (quoted * BigInt(10_000 - bps)) / 10_000n;
}

function Field({ label, hint, children }: { label: string; hint: string; children: React.ReactNode }) {
  return (
    <label className="flex flex-col gap-1 rounded-xl bg-surface-container-low p-3">
      <span className="flex items-center justify-between font-label-xs text-label-xs uppercase text-outline">
        {label}
        <span className="rounded bg-surface-container-high px-2 py-0.5 font-mono-sm text-mono-sm normal-case tracking-normal text-on-surface">{hint}</span>
      </span>
      {children}
    </label>
  );
}

function Quote({
  side,
  coin,
  buy,
  sell,
  slippageSet,
  quotedOut,
  lockFee,
  settled,
  feeLabel,
  slippagePct,
}: {
  side: Side;
  coin: Coin;
  buy: BuyQuote | null;
  sell: SellQuote | null;
  slippageSet: boolean;
  quotedOut: bigint | null;
  lockFee: boolean;
  settled: boolean;
  feeLabel: string;
  slippagePct: number;
}) {
  return (
    <div className="flex flex-col gap-1.5 rounded-xl bg-surface-container-low p-4 font-body-sm text-body-sm">
      <p className="font-label-xs text-label-xs uppercase text-outline">
        {quotedOut !== null ? "V4Quoter, hook fee included" : "Hook split at the displayed price"}
      </p>
      {side === "buy" && buy && (
        <ul className="space-y-1">
          <Row label={`HYPE fee, ${feeLabel} of what you pay`} value={`${formatWei(buy.treasury)} HYPE`} />
          <Row label="HYPE to the pool" value={`${formatWei(buy.toPool)} HYPE`} />
          <Row label="Coins from the pool" value={`${formatWei(buy.tokensFromPool)} ${coin.symbol}`} />
          {coin.mode === "no-jeet" && (
            <Row
              label={lockFee ? "Locked coin fee" : "Coin fee to the treasury"}
              value={`${formatWei(buy.coinFee)} ${coin.symbol}`}
            />
          )}
          <Row label="To your wallet" value={`${formatWei(quotedOut ?? buy.toWallet)} ${coin.symbol}`} />
          <Row
            label="Minimum to wallet"
            value={
              slippageSet
                ? `${formatWei(quotedOut === null ? buy.minimumToWallet : applyQuotedMin(quotedOut, slippagePct))} ${coin.symbol}`
                : "Set slippage"
            }
          />
        </ul>
      )}
      {side === "sell" && sell && (
        <ul className="space-y-1">
          <Row label="HYPE from the pool" value={`${formatWei(sell.poolHype)} HYPE`} />
          <Row label={`HYPE fee, ${feeLabel} of that output`} value={`${formatWei(sell.treasury)} HYPE`} />
          <Row label="To your wallet" value={`${formatWei(quotedOut ?? sell.toWallet)} HYPE`} />
          <Row
            label="Minimum HYPE"
            value={
              slippageSet
                ? `${formatWei(quotedOut === null ? sell.minimumHype : applyQuotedMin(quotedOut, slippagePct))} HYPE`
                : "Set slippage"
            }
          />
        </ul>
      )}
      {!buy && !sell && <p className="text-on-surface-variant">Enter an amount to see the split.</p>}
      {quotedOut === null && (buy || sell) && (
        <p className="text-on-surface-variant">Not a V4Quoter result. This coin has no pool yet. The quoter is called once the hook address is set.</p>
      )}
      {coin.mode === "no-jeet" && side === "buy" && settled && (
        <p className="text-on-surface-variant">Past 24 hours the 1% coin fee goes to the treasury. It is not locked.</p>
      )}
      {coin.mode === "plain" && side === "buy" && <p className="text-on-surface-variant">Plain mode does not take a coin fee.</p>}
    </div>
  );
}

function Row({ label, value }: { label: string; value: string }) {
  return (
    <li className="flex items-baseline justify-between gap-3">
      <span className="text-on-surface-variant">{label}</span>
      <span className="text-right font-mono-sm text-mono-sm text-on-surface">{value}</span>
    </li>
  );
}

function formatWei(value: bigint): string {
  const asNumber = Number(formatUnits(value, 18));
  if (!Number.isFinite(asNumber)) return formatUnits(value, 18);
  return formatHype(asNumber);
}
