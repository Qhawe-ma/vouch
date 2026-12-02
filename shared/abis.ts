import factory from "./abi/LaunchFactory.json";
import hook from "./abi/LaunchHook.json";
import lens from "./abi/LaunchLens.json";
import router from "./abi/LaunchRouter.json";
import token from "./abi/LaunchToken.json";

/**
 * Foundry ABIs from the contracts build. ABI_READY means the encoding matches
 * that build. Contract addresses are still the zero address until a deploy.
 *
 * burnForfeited and sweepForfeited are in the hook ABI because they are on
 * the contract. No page calls them.
 */
export const ABI_READY = true;

export const launchFactoryAbi = factory;
export const launchHookAbi = hook;
export const launchLensAbi = lens;
export const launchRouterAbi = router;
export const launchTokenAbi = token;

/** Present so a reviewer can see they stay out of the client. */
export const ownerOnlyFunctions = ["burnForfeited", "sweepForfeited"] as const;

/**
 * V4Quoter.quoteExactInputSingle, as declared in the contracts' smoke test.
 * The fork test checks that this quote includes the hook fee.
 */
export const v4QuoterAbi = [
  {
    type: "function",
    name: "quoteExactInputSingle",
    stateMutability: "nonpayable",
    inputs: [
      {
        name: "params",
        type: "tuple",
        components: [
          { name: "poolKey", type: "tuple", components: [
            { name: "currency0", type: "address" },
            { name: "currency1", type: "address" },
            { name: "fee", type: "uint24" },
            { name: "tickSpacing", type: "int24" },
            { name: "hooks", type: "address" },
          ] },
          { name: "zeroForOne", type: "bool" },
          { name: "exactAmount", type: "uint128" },
          { name: "hookData", type: "bytes" },
        ],
      },
    ],
    outputs: [
      { name: "amountOut", type: "uint256" },
      { name: "gasEstimate", type: "uint256" },
    ],
  },
] as const;
