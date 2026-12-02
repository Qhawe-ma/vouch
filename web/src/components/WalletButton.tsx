"use client";

import { CHAIN_ID } from "@shared/constants";
import { formatEther } from "viem";
import { useEffect, useState } from "react";
import { useBalance, useChainId, useConnect, useConnection, useDisconnect, useSwitchChain } from "wagmi";
import { Sheet } from "@/components/Sheet";
import { formatHype, shortAddress } from "@/lib/format";

export function WalletButton() {
  const [mounted, setMounted] = useState(false);
  const [open, setOpen] = useState(false);
  const connection = useConnection();
  const chainId = useChainId();
  const { connect, connectors, error, isPending, reset } = useConnect();
  const { disconnect } = useDisconnect();
  const { switchChain, isPending: switching, error: switchError } = useSwitchChain();
  const balance = useBalance({
    address: connection.address,
    chainId: CHAIN_ID,
    query: { enabled: mounted && Boolean(connection.address) },
  });

  useEffect(() => setMounted(true), []);

  function show() {
    reset();
    setOpen(true);
  }

  const onElysium = chainId === CHAIN_ID;
  const label =
    mounted && connection.address
      ? shortAddress(connection.address)
      : "Connect";

  return (
    <>
      <button
        type="button"
        onClick={show}
        className="inline-flex h-11 items-center gap-2 rounded-lg bg-primary-container px-3 font-body-sm text-body-sm font-semibold text-on-primary transition-colors hover:bg-primary md:h-9 md:px-4 md:font-body-md md:text-body-md md:font-medium"
      >
        {mounted && connection.address && !onElysium && (
          <span className="h-1.5 w-1.5 rounded-full bg-[#c4a574]" aria-hidden="true" />
        )}
        {mounted && connection.address && onElysium && (
          <span className="h-1.5 w-1.5 rounded-full bg-brand-bright" aria-hidden="true" />
        )}
        {label}
      </button>
      <Sheet open={open} title="Wallet" onClose={() => setOpen(false)}>
        <p className="mb-3 text-xs text-muted">Elysium mainnet · chain 99901 · gas in HYPE</p>
        <div className="space-y-4">
          {!mounted || !connection.address ? (
            <>
              <p className="text-sm leading-relaxed text-ink-soft">
                Connect a browser wallet. Vouch will ask it to use Elysium. Buys and sells are signed in that wallet.
              </p>
              {connectors.length === 0 ? (
                <p className="text-sm text-ink-soft">No injected wallet was found in this browser.</p>
              ) : (
                <ul className="space-y-2">
                  {connectors.map((connector) => (
                    <li key={connector.uid}>
                      <button
                        type="button"
                        disabled={isPending}
                        onClick={() => connect({ connector, chainId: CHAIN_ID })}
                        className="flex h-10 w-full items-center justify-between rounded-md border border-line-strong px-3 text-sm hover:bg-warm disabled:opacity-60"
                      >
                        <span>{connector.name}</span>
                        <span className="text-xs text-muted">{isPending ? "Waiting" : "Connect"}</span>
                      </button>
                    </li>
                  ))}
                </ul>
              )}
              {error && <p className="text-sm text-brand">{error.message}</p>}
            </>
          ) : (
            <>
              <dl className="space-y-2 text-sm">
                <div className="flex items-baseline justify-between gap-3">
                  <dt className="text-muted">Address</dt>
                  <dd className="num">{shortAddress(connection.address)}</dd>
                </div>
                <div className="flex items-baseline justify-between gap-3">
                  <dt className="text-muted">Chain</dt>
                  <dd>{onElysium ? "Elysium 99901" : `Other chain (${chainId})`}</dd>
                </div>
                <div className="flex items-baseline justify-between gap-3">
                  <dt className="text-muted">HYPE</dt>
                  <dd className="num">
                    {balance.isLoading
                      ? "Reading"
                      : balance.data
                        ? formatHype(Number(formatEther(balance.data.value)), 6)
                        : "Unavailable"}
                  </dd>
                </div>
              </dl>
              {!onElysium && (
                <button
                  type="button"
                  disabled={switching}
                  onClick={() => switchChain({ chainId: CHAIN_ID })}
                  className="h-10 w-full rounded-md bg-brand-deep text-sm font-medium text-brand-ink disabled:opacity-60"
                >
                  {switching ? "Switching" : "Switch to Elysium"}
                </button>
              )}
              {switchError && <p className="text-sm text-brand">{switchError.message}</p>}
              {balance.error && (
                <p className="text-xs leading-relaxed text-muted">
                  The balance read failed. The public RPC answered chain 99901 from this app during setup; a wallet can still be on a different network.
                </p>
              )}
              <button
                type="button"
                onClick={() => disconnect()}
                className="h-10 w-full rounded-md border border-line-strong text-sm hover:bg-warm"
              >
                Disconnect
              </button>
            </>
          )}
        </div>
      </Sheet>
    </>
  );
}
