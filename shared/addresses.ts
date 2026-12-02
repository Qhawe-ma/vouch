/**
 * Single address book for Vouch on Elysium mainnet (chain 99901).
 *
 * Vouch's own contracts are not deployed. Those four are the zero address on
 * purpose. Replace them here after a deploy — the app reads only this file.
 *
 * The Uniswap v4 addresses below were checked live on 1 December 2026 and are
 * not placeholders.
 */

export const ZERO_ADDRESS = "0x0000000000000000000000000000000000000000" as const;

export const addresses = {
  /** TODO: LaunchFactory from the deploy script. */
  launchFactory: ZERO_ADDRESS,
  /** TODO: LaunchHook from the deploy script. */
  launchHook: ZERO_ADDRESS,
  /** TODO: LaunchRouter from the deploy script. */
  launchRouter: ZERO_ADDRESS,
  /** TODO: LaunchLens from the deploy script. */
  launchLens: ZERO_ADDRESS,
  /** TODO: LaunchToken master clone address, printed by the deploy script. */
  launchTokenMaster: ZERO_ADDRESS,

  poolManager: "0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1",
  stateView: "0x27eD73aE0652fdCf71d6793412A7525f32bE9dfE",
  positionManager: "0x1d1C51b9d07fD27d36412A2b66CC23D19Eb3E518",
  v4Quoter: "0x379F556c5a748BD7Cc9baF0F7A344094Ac1814f5",
  universalRouter: "0x1B341FDD55d56F8E08409A2C25DDFad93Eb03C1a",
  permit2: "0x000000000022D473030F116dDEE9F6B43aC78BA3",
} as const;

export function contractsDeployed(): boolean {
  return (
    addresses.launchFactory !== ZERO_ADDRESS &&
    addresses.launchHook !== ZERO_ADDRESS &&
    addresses.launchRouter !== ZERO_ADDRESS &&
    addresses.launchLens !== ZERO_ADDRESS
  );
}
