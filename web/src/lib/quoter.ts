import { addresses, contractsDeployed } from "@shared/addresses";
import { v4QuoterAbi } from "@shared/abis";
import { DYNAMIC_FEE_FLAG, TICK_SPACING } from "@shared/constants";
import { createPublicClient, http, zeroAddress, type Address } from "viem";
import { elysium } from "./chain";

const client = createPublicClient({
  chain: elysium,
  transport: http(elysium.rpcUrls.default.http[0]),
});

/**
 * V4Quoter.quoteExactInputSingle. The contracts' fork test checks that the
 * quoted amount already includes the hook fee. Empty hookData is what the
 * smoke test passes. The coin skim is the same size either way. Only whether
 * it is locked depends on the router being the sender.
 *
 * Returns null when Vouch is not deployed, or when the quoter reverts
 * (a sample coin has no pool).
 */
export async function quoteExactInputSingle(input: {
  token: Address;
  zeroForOne: boolean;
  exactAmount: bigint;
}): Promise<bigint | null> {
  if (!contractsDeployed()) return null;
  if (input.exactAmount <= 0n || input.exactAmount > 2n ** 128n - 1n) return null;
  try {
    const { result } = await client.simulateContract({
      address: addresses.v4Quoter,
      abi: v4QuoterAbi,
      functionName: "quoteExactInputSingle",
      args: [
        {
          poolKey: {
            currency0: zeroAddress,
            currency1: input.token,
            fee: DYNAMIC_FEE_FLAG,
            tickSpacing: TICK_SPACING,
            hooks: addresses.launchHook,
          },
          zeroForOne: input.zeroForOne,
          exactAmount: input.exactAmount,
          hookData: "0x",
        },
      ],
    });
    return result[0];
  } catch {
    return null;
  }
}
