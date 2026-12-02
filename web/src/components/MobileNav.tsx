"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { Icon } from "@/components/Icon";

const items = [
  { href: "/", label: "Coins", icon: "toll", match: (path: string) => path === "/" },
  { href: "/launch", label: "Launch", icon: "rocket_launch", match: (path: string) => path.startsWith("/launch") },
  { href: "/how-it-works", label: "How it works", icon: "help", match: (path: string) => path.startsWith("/how-it-works") },
  { href: "/bridge", label: "Bridge", icon: "swap_horiz", match: (path: string) => path.startsWith("/bridge") },
];

export function MobileNav() {
  const path = usePathname();
  if (path.startsWith("/coin/")) return null;
  return (
    <nav className="fixed bottom-0 z-40 w-full bg-surface/90 shadow-[0_-1px_8px_rgba(0,0,0,0.04)] backdrop-blur-xl md:hidden">
      <div className="flex h-16 items-center justify-around px-2">
        {items.map((item) => {
          const active = item.match(path);
          return (
            <Link
              key={item.href}
              href={item.href}
              aria-current={active ? "page" : undefined}
              className={`flex min-h-11 min-w-11 flex-col items-center justify-center gap-1 px-2 ${
                active ? "font-semibold text-primary" : "text-on-surface-variant"
              }`}
            >
              <Icon name={item.icon} className="text-[20px]" />
              <span className="font-label-xs text-label-xs">{item.label}</span>
            </Link>
          );
        })}
      </div>
    </nav>
  );
}
