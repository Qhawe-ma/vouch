"use client";

import { useState } from "react";
import { useNow } from "@/app/providers";
import { Icon } from "@/components/Icon";
import { LocksPanel } from "@/components/LocksPanel";
import { Usd } from "@/components/Usd";
import { tradesFor, tradeUrl, type Coin } from "@/lib/data";
import { formatAge, formatHype, formatTokens, shortAddress } from "@/lib/format";

export function TradesPanel({ coin }: { coin: Coin }) {
  const now = useNow();
  const [tab, setTab] = useState<"trades" | "locks">("trades");
  const trades = tradesFor(coin);
  const tabs = coin.mode === "no-jeet" ? (["trades", "locks"] as const) : (["trades"] as const);

  return (
    <section className="flex flex-col gap-3 lg:gap-space-md lg:rounded-xl lg:bg-surface-container lg:p-space-lg lg:shadow-sm" aria-labelledby="trades-heading">
      <div className="flex items-center justify-between gap-2 sm:items-center">
        <div className="flex flex-col gap-1">
          <h2 id="trades-heading" className="font-headline-sm text-headline-sm text-on-surface">
            {tab === "locks" ? "My locks" : "Trades"}
          </h2>
          <p className="hidden max-w-xl font-body-sm text-body-sm text-on-surface-variant sm:block">
            Sample rows, shaped like FeeTaken and, on a no-jeet buy, CoinFeeTaken. Not an indexer feed. The transaction hashes are not on Elysium.
          </p>
        </div>
        <div role="tablist" aria-label="Coin activity" className="inline-flex shrink-0 items-center gap-1 rounded-xl bg-surface-container-low p-1">
          {tabs.map((item) => (
            <button
              key={item}
              type="button"
              role="tab"
              aria-selected={tab === item}
              onClick={() => setTab(item)}
              className={`rounded-lg px-3 py-1.5 font-body-sm text-body-sm font-medium ${
                tab === item ? "bg-surface-container-high text-on-surface" : "text-on-surface-variant hover:text-on-surface"
              }`}
            >
              {item === "trades" ? "Trades" : "My locks"}
            </button>
          ))}
        </div>
      </div>

      {tab === "locks" ? (
        <LocksPanel coin={coin} embedded />
      ) : (
        <>
          <div className="hidden overflow-x-auto md:block">
            <table className="w-full border-collapse text-left">
              <thead>
                <tr className="font-label-xs text-label-xs uppercase text-outline">
                  <th className="py-2.5 pr-4 font-medium">Time</th>
                  <th className="py-2.5 pr-4 font-medium">Type</th>
                  <th className="py-2.5 pr-4 font-medium">Wallet</th>
                  <th className="py-2.5 pr-4 text-right font-medium">HYPE</th>
                  <th className="py-2.5 pr-4 text-right font-medium">{coin.symbol}</th>
                  <th className="py-2.5 pr-4 text-right font-medium">Value</th>
                  {coin.mode === "no-jeet" && <th className="py-2.5 pr-4 text-right font-medium">Coin fee</th>}
                  <th className="py-2.5 text-right font-medium">Tx</th>
                </tr>
              </thead>
              <tbody className="font-mono-sm text-mono-sm tabular-nums">
                {trades.map((trade, index) => (
                  <tr key={trade.id} className={index % 2 === 0 ? "bg-surface-container-low/50" : ""}>
                    <td className="py-3 pr-4 text-on-surface-variant">{formatAge(trade.time, now)}</td>
                    <td className={`py-3 pr-4 font-medium ${trade.isBuy ? "text-secondary" : "text-error"}`}>
                      {trade.isBuy ? "Buy" : "Sell"}
                    </td>
                    <td className="py-3 pr-4 text-on-surface">{shortAddress(trade.wallet)}</td>
                    <td className="py-3 pr-4 text-right text-on-surface">{formatHype(trade.hypeAmount)}</td>
                    <td className="py-3 pr-4 text-right text-on-surface">{formatTokens(trade.tokens)}</td>
                    <td className="py-3 pr-4 text-right text-on-surface">
                      <Usd hype={trade.hypeAmount} />
                    </td>
                    {coin.mode === "no-jeet" && (
                      <td className="py-3 pr-4 text-right text-on-surface-variant">
                        {trade.coinFee === undefined
                          ? "—"
                          : trade.escrowed
                            ? `${formatTokens(trade.coinFee)} locked`
                            : `${formatTokens(trade.coinFee)} to treasury`}
                      </td>
                    )}
                    <td className="py-3 text-right">
                      <TxLink hash={trade.txHash} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <ul className="flex flex-col gap-2.5 md:hidden">
            {trades.map((trade) => (
              <li key={trade.id} className="flex flex-col gap-2.5 rounded-xl bg-surface-container p-3.5">
                <div className="flex items-center justify-between gap-2">
                  <div className="flex min-w-0 items-center gap-2">
                    <span
                      className={`rounded-lg px-2 py-0.5 font-label-xs text-label-xs uppercase ${
                        trade.isBuy ? "bg-secondary-container/30 text-secondary" : "bg-error-container/30 text-error"
                      }`}
                    >
                      {trade.isBuy ? "Buy" : "Sell"}
                    </span>
                    <span className="font-mono-sm text-mono-sm text-on-surface-variant">{formatAge(trade.time, now)}</span>
                    <span className="truncate font-mono-sm text-mono-sm text-on-surface">{shortAddress(trade.wallet)}</span>
                  </div>
                  <TxLink hash={trade.txHash} />
                </div>
                <div className="grid grid-cols-3 gap-2">
                  <Field label="HYPE" value={formatHype(trade.hypeAmount)} />
                  <Field label={coin.symbol} value={formatTokens(trade.tokens)} />
                  <div className="flex flex-col items-end">
                    <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">Value</span>
                    <Usd hype={trade.hypeAmount} className="font-mono-sm text-mono-sm text-on-surface" />
                  </div>
                </div>
                {coin.mode === "no-jeet" && (
                  <div className="flex items-center justify-between font-body-sm text-body-sm text-on-surface-variant">
                    <span>Coin fee</span>
                    <span className="font-mono-sm text-mono-sm text-primary">
                      {trade.coinFee === undefined
                        ? "—"
                        : trade.escrowed
                          ? `${formatTokens(trade.coinFee)} locked`
                          : `${formatTokens(trade.coinFee)} to treasury`}
                    </span>
                  </div>
                )}
              </li>
            ))}
          </ul>
        </>
      )}
    </section>
  );
}

function Field({ label, value }: { label: string; value: string }) {
  return (
    <div className="flex flex-col">
      <span className="font-label-xs text-label-xs uppercase text-on-surface-variant">{label}</span>
      <span className="font-mono-sm text-mono-sm text-on-surface">{value}</span>
    </div>
  );
}

function TxLink({ hash }: { hash: string }) {
  return (
    <a
      href={tradeUrl(hash)}
      className="inline-flex items-center gap-1 font-mono-sm text-mono-sm text-primary"
      title="Sample hash. This is not a transaction on Elysium."
    >
      {shortAddress(hash)}
      <Icon name="open_in_new" className="text-[14px]" />
    </a>
  );
}
