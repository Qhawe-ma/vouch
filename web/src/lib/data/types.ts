export type Mode = "plain" | "no-jeet";

/**
 * Graduated is the hook's flag, at about 16.8×.
 * About to graduate is not in the contracts or LaunchLens. It exists only as a
 * hand label on sample coins.
 */
export type Stage = "new" | "about_to_graduate" | "graduated";

export type LockStatus = "locked" | "claimable" | "forfeited";

export type LockSlice = {
  id: string;
  amount: number;
  boughtAt: number;
  unlockAt: number;
  status: LockStatus;
};

export type PricePoint = {
  t: number;
  price: number;
};

export type Coin = {
  id: string;
  name: string;
  symbol: string;
  mode: Mode;
  /**
   * Sample-only label. LaunchLens has no about-to-graduate cutoff.
   * A live coin is Graduated only when the hook's `graduated` flag is set.
   */
  stage: Stage;
  /** Hook flag. Sample coins with progress at 10_000 are treated as graduated. */
  graduated: boolean;
  /** False once the coin comes from LaunchLens. */
  sample: boolean;
  /** 0–10_000. Seed HYPE collected against seed HYPE at the 16.8× line. */
  graduationProgressBps: number;
  /** HYPE per whole token. */
  priceHype: number;
  marketCapHype: number;
  /** Pool creation time. The coin-fee clock starts here. */
  poolCreatedAt: number;
  seedHype: number;
  prices: PricePoint[];
  /** Sample slices. getWalletLocks does not return them. The panel aggregates this into the lens tuple. */
  locks: LockSlice[];
};

/** LaunchLens.WalletLocks. Amounts are whole tokens in the sample, wei on chain. */
export type WalletLockView = {
  active: number;
  claimableNow: number;
  nextUnlockAt: number;
  lastUnlockAt: number;
  activeSlices: number;
};

export type DataSource = "mock" | "chain";

export const STAGE_LABEL: Record<Stage, string> = {
  new: "New",
  about_to_graduate: "About to graduate",
  graduated: "Graduated",
};
