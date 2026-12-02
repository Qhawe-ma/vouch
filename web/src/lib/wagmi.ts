import { createConfig, http } from "wagmi";
import { injected } from "wagmi/connectors/injected";
import { elysium } from "./chain";

export const wagmiConfig = createConfig({
  chains: [elysium],
  connectors: [
    injected({
      shimDisconnect: true,
    }),
  ],
  transports: {
    [elysium.id]: http(elysium.rpcUrls.default.http[0]),
  },
  ssr: true,
});
