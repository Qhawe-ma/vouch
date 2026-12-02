import { defineChain } from "viem";
import { CHAIN_ID, CHAIN_NAME, EXPLORER_URL, RPC_URL } from "@shared/constants";

export const elysium = defineChain({
  id: CHAIN_ID,
  name: CHAIN_NAME,
  nativeCurrency: {
    name: "HYPE",
    symbol: "HYPE",
    decimals: 18,
  },
  rpcUrls: {
    default: { http: [RPC_URL] },
  },
  blockExplorers: {
    default: {
      name: "Elysium Explorer",
      url: EXPLORER_URL,
    },
  },
});
