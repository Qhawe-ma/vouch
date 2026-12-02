"use client";

import { Suspense } from "react";
import { usePathname } from "next/navigation";
import { Footer } from "./Footer";
import { Header } from "./Header";
import { MobileNav } from "./MobileNav";

export function Shell({ children }: { children: React.ReactNode }) {
  const path = usePathname();
  const coin = path.startsWith("/coin/");
  return (
    <div className="flex min-h-screen flex-col bg-surface">
      <a
        href="#content"
        className="sr-only focus:not-sr-only focus:absolute focus:left-3 focus:top-3 focus:z-50 focus:bg-surface-container focus:px-3 focus:py-2"
      >
        Skip to content
      </a>
      <Suspense fallback={<div className="fixed top-0 h-14 w-full bg-surface-container-low md:h-16" />}>
        <Header />
      </Suspense>
      <main id="content" className={`w-full flex-1 bg-surface pt-14 md:pt-16 ${coin ? "pb-24 md:pb-0" : "pb-24 md:pb-0"}`}>
        <div className="mx-auto w-full max-w-[1360px] px-4 py-5 md:px-6 md:py-8">{children}</div>
      </main>
      <Footer />
      <MobileNav />
    </div>
  );
}
