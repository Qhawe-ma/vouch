/**
 * Figures taken from the Vouch platform plan (1 December 2026).
 * Do not treat the USD rate as a live price.
 */

export const CHAIN_ID = 99901;
export const CHAIN_NAME = "Elysium";
export const RPC_URL = "https://rpc.elysium.kinetiq.xyz";
export const EXPLORER_URL = "https://elysium.kinetiq.xyz/explorer";

/** Native gas token. 18 decimals, confirmed against Elysium's public network settings. */
export const HYPE_DECIMALS = 18;

/** Fixed supply minted once to the hook. */
export const TOKEN_SUPPLY = 1_000_000_000;

/** Default opening tick 169800 is about this FDV, in HYPE, on 1B tokens. */
export const OPENING_FDV_HYPE = 42;

/**
 * Plan reference price used only to show the launch fee as about $2.
 * TODO: USD from an external HYPE price. The plan names the need and not the feed.
 */
export const HYPE_USD_REFERENCE = 69.65;

/** About $2 at the reference price. Cap is 0.5 HYPE. The Safe can set a lower fee. */
export const LAUNCH_FEE_HYPE = 0.029;
export const LAUNCH_FEE_CAP_HYPE = 0.5;

/**
 * Swap fees are pips: 1_000_000 = 100%. The hook starts at MAX_SWAP_FEE_PIPS
 * (1%) and the Safe can only lower it. On an exact-in buy the fee is this
 * share of the gross HYPE paid, taken before the swap. On an exact-in sell it
 * is this share of the HYPE the pool outputs.
 */
export const PIPS = 1_000_000;
export const MAX_SWAP_FEE_PIPS = 10_000;

/** Uniswap v4 dynamic-fee flag. Every Vouch pool uses it, with tick spacing 200. */
export const DYNAMIC_FEE_FLAG = 0x800000;
export const TICK_SPACING = 200;

/** LaunchToken.initialize rejects outside these byte lengths. Empty uri is allowed. */
export const MAX_NAME_BYTES = 64;
export const MAX_SYMBOL_BYTES = 16;
export const MAX_URI_BYTES = 512;

/** LaunchFactory.LaunchMode. Plain = 0, NoJeet = 1. */
export const LAUNCH_MODE_PLAIN = 0;
export const LAUNCH_MODE_NO_JEET = 1;

export const FEE_WINDOW_SECONDS = 86_400;
export const LOCK_SECONDS = 86_400;
export const LOCK_CAP = 16;

/** Cosmetic graduated line: +28,200 ticks, about 16.8× the opening price. */
export const GRADUATION_MULTIPLE = 16.8;
export const GRADUATION_BPS = 10_000;

/**
 * Anchor for sample coins so server and client render the same fee on first paint.
 * The clock moves to real time after mount.
 */
export const REFERENCE_NOW_MS = Date.UTC(2026, 11, 1, 8, 32, 0);
