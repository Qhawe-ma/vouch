import { ABI_READY, launchLensAbi } from "@shared/abis";
import { addresses, contractsDeployed } from "@shared/addresses";
import { createPublicClient, formatEther, http, type Address } from "viem";
import { elysium } from "@/lib/chain";
import type { Coin, WalletLockView } from "./types";

const client = createPublicClient({
  chain: elysium,
  transport: http(elysium.rpcUrls.default.http[0]),
});

/**
 * On-chain reads. LaunchLens has getTokenInfo and getWalletLocks.
 * It does not enumerate coins, so the list stays on the sample catalog
 * until an indexer exists.
 */
export function chainReadsReady(): boolean {
  return contractsDeployed() && ABI_READY;
}

export async function loadCoinsFromChain(): Promise<Coin[]> {
  throw new Error("LaunchLens has no coin list. getTokenInfo reads one address. An indexer has to supply the list.");
}

export async function readTokenInfo(token: Address): Promise<Record<string, unknown> | null> {
  if (!chainReadsReady()) return null;
  const info = await client.readContract({
    address: addresses.launchLens,
    abi: launchLensAbi,
    functionName: "getTokenInfo",
    args: [token],
  });
  return info as Record<string, unknown>;
}

export async function readWalletLocks(token: Address, wallet: Address): Promise<WalletLockView | null> {
  if (!chainReadsReady()) return null;
  const locks = (await client.readContract({
    address: addresses.launchLens,
    abi: launchLensAbi,
    functionName: "getWalletLocks",
    args: [token, wallet],
  })) as {
    active: bigint;
    claimableNow: bigint;
    nextUnlockAt: bigint;
    lastUnlockAt: bigint;
    activeSlices: bigint;
  };
  return {
    active: Number(formatEther(locks.active)),
    claimableNow: Number(formatEther(locks.claimableNow)),
    nextUnlockAt: Number(locks.nextUnlockAt) * 1000,
    lastUnlockAt: Number(locks.lastUnlockAt) * 1000,
    activeSlices: Number(locks.activeSlices),
  };
}
