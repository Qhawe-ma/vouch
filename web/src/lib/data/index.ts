import { chainReadsReady } from "./chain";
import { MOCK_COINS } from "./mock";
import type { Coin, DataSource, Stage } from "./types";

export type Catalog = {
  source: DataSource;
  coins: Coin[];
};

/**
 * The only data entry the pages use.
 * Mock listings stay in place until LaunchLens (or a later indexer) can answer.
 */
export async function loadCatalog(): Promise<Catalog> {
  if (chainReadsReady()) {
    const { loadCoinsFromChain } = await import("./chain");
    const coins = await loadCoinsFromChain();
    return { source: "chain", coins };
  }
  return { source: "mock", coins: MOCK_COINS };
}

export function mockCatalog(): Catalog {
  return { source: "mock", coins: MOCK_COINS };
}

export function getCoin(id: string): Coin | undefined {
  // TODO: a deployed LaunchLens should answer this for any coin, not only the sample list.
  const key = id.toLowerCase();
  return MOCK_COINS.find((coin) => coin.id.toLowerCase() === key);
}

export function displayStage(coin: Coin): Stage {
  if (coin.graduated || coin.graduationProgressBps >= 10_000) return "graduated";
  // LaunchLens and the hook do not define an about-to-graduate line.
  // Sample coins may still carry that label. A live coin stays New until graduated.
  if (!coin.sample) return "new";
  return coin.stage === "graduated" ? "new" : coin.stage;
}

/** Fold sample slices into the LaunchLens.WalletLocks tuple. Forfeited slices are not in that tuple. */
export function walletLocksFromSample(coin: Coin, now: number) {
  let active = 0;
  let claimableNow = 0;
  let activeSlices = 0;
  let nextUnlockAt = 0;
  let lastUnlockAt = 0;
  for (const slice of coin.locks) {
    if (slice.status === "forfeited") continue;
    if (slice.status === "claimable" || slice.unlockAt <= now) {
      claimableNow += slice.amount;
      continue;
    }
    active += slice.amount;
    activeSlices += 1;
    if (nextUnlockAt === 0 || slice.unlockAt < nextUnlockAt) nextUnlockAt = slice.unlockAt;
    if (slice.unlockAt > lastUnlockAt) lastUnlockAt = slice.unlockAt;
  }
  return { active, claimableNow, nextUnlockAt, lastUnlockAt, activeSlices };
}

export type { Coin, DataSource, LockSlice, Mode, PricePoint, Stage } from "./types";
export { tradesFor, tradeUrl, type SampleTrade } from "./trades";
export { STAGE_LABEL } from "./types";
