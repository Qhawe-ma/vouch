import { HYPE_USD_REFERENCE } from "@shared/constants";

export function formatHype(value: number, digits = 4): string {
  if (!Number.isFinite(value)) return "—";
  const abs = Math.abs(value);
  if (abs === 0) return "0";
  if (abs >= 1000) {
    return value.toLocaleString("en-US", { maximumFractionDigits: 2 });
  }
  if (abs >= 1) {
    return value.toLocaleString("en-US", {
      minimumFractionDigits: 2,
      maximumFractionDigits: Math.min(digits, 4),
    });
  }
  if (abs >= 0.0001) {
    return value.toLocaleString("en-US", { maximumSignificantDigits: digits });
  }
  return value.toExponential(2);
}

/** Single conversion. A live HYPE price replaces HYPE_USD_REFERENCE later. */
export function hypeToUsd(hype: number): number {
  return hype * HYPE_USD_REFERENCE;
}

const SUBSCRIPT = ["₀", "₁", "₂", "₃", "₄", "₅", "₆", "₇", "₈", "₉"];

export type UsdFormat =
  | { kind: "plain"; text: string }
  | { kind: "sub"; zeros: number; digits: string };

/** Compact dollars. Tiny prices use a subscript zero count: $0.0₅497 is $0.00000497. */
export function formatUsd(usd: number): UsdFormat {
  if (!Number.isFinite(usd)) return { kind: "plain", text: "—" };
  const sign = usd < 0 ? "-" : "";
  const abs = Math.abs(usd);
  if (abs === 0) return { kind: "plain", text: "$0" };
  if (abs >= 1_000_000_000) return { kind: "plain", text: `${sign}$${compact(abs / 1e9)}B` };
  if (abs >= 1_000_000) return { kind: "plain", text: `${sign}$${compact(abs / 1e6)}M` };
  if (abs >= 1_000) return { kind: "plain", text: `${sign}$${compact(abs / 1e3)}K` };
  if (abs >= 1) {
    return {
      kind: "plain",
      text: `${sign}$${abs.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`,
    };
  }
  if (abs >= 0.01) {
    return {
      kind: "plain",
      text: `${sign}$${abs.toLocaleString("en-US", { minimumFractionDigits: 4, maximumFractionDigits: 4 })}`,
    };
  }
  const exp = Math.floor(Math.log10(abs));
  const zeros = -exp - 1;
  const mantissa = abs / 10 ** exp;
  const digits = mantissa.toFixed(2).replace(".", "");
  return { kind: "sub", zeros, digits: `${sign}${digits}` };
}

export function formatUsdText(usd: number): string {
  const formatted = formatUsd(usd);
  if (formatted.kind === "plain") return formatted.text;
  const zeros = String(formatted.zeros)
    .split("")
    .map((digit) => SUBSCRIPT[Number(digit)])
    .join("");
  return `$0.0${zeros}${formatted.digits}`;
}

export function formatUsdFromHype(hype: number): string {
  return formatUsdText(hypeToUsd(hype));
}

function compact(value: number): string {
  const digits = value >= 100 ? 0 : value >= 10 ? 1 : 2;
  return value.toFixed(digits).replace(/\.0+$/, "").replace(/(\.\d)0$/, "$1");
}

export function formatTokens(value: number): string {
  if (!Number.isFinite(value)) return "—";
  return value.toLocaleString("en-US", { maximumFractionDigits: 0 });
}

export function shortAddress(address: string): string {
  if (address.length < 12) return address;
  return `${address.slice(0, 6)}…${address.slice(-4)}`;
}

export function formatAge(from: number, now: number): string {
  const seconds = Math.max(0, Math.floor((now - from) / 1000));
  if (seconds < 60) return `${seconds}s`;
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return `${minutes}m`;
  const hours = Math.floor(minutes / 60);
  if (hours < 48) return `${hours}h`;
  return `${Math.floor(hours / 24)}d`;
}

export function formatDuration(ms: number): string {
  const total = Math.max(0, Math.floor(ms / 1000));
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  const seconds = total % 60;
  if (hours > 0) return `${hours}h ${minutes.toString().padStart(2, "0")}m`;
  if (minutes > 0) return `${minutes}m ${seconds.toString().padStart(2, "0")}s`;
  return `${seconds}s`;
}

export function formatClock(ms: number): string {
  return new Intl.DateTimeFormat("en-GB", {
    hour: "2-digit",
    minute: "2-digit",
    day: "numeric",
    month: "short",
    timeZone: "UTC",
  }).format(ms);
}
