"use client";

import { REFERENCE_NOW_MS } from "@shared/constants";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { createContext, useContext, useEffect, useState } from "react";
import { WagmiProvider } from "wagmi";
import { wagmiConfig } from "@/lib/wagmi";

const NowContext = createContext(REFERENCE_NOW_MS);

export function useNow(): number {
  return useContext(NowContext);
}

export function Providers({ children }: { children: React.ReactNode }) {
  const [queryClient] = useState(() => new QueryClient());
  const [now, setNow] = useState(REFERENCE_NOW_MS);

  useEffect(() => {
    const tick = () => setNow(Date.now());
    tick();
    const id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, []);

  return (
    <WagmiProvider config={wagmiConfig}>
      <QueryClientProvider client={queryClient}>
        <NowContext.Provider value={now}>{children}</NowContext.Provider>
      </QueryClientProvider>
    </WagmiProvider>
  );
}
