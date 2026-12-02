"use client";

import Link from "next/link";
import { usePathname, useRouter, useSearchParams } from "next/navigation";
import { useEffect, useId, useRef, useState } from "react";
import { Icon } from "@/components/Icon";
import { Mark } from "@/components/Mark";
import { WalletButton } from "@/components/WalletButton";

const links = [
  { href: "/", label: "Coins", match: (path: string) => path === "/" || path.startsWith("/coin") },
  { href: "/launch", label: "Launch", match: (path: string) => path.startsWith("/launch") },
  { href: "/how-it-works", label: "How it works", match: (path: string) => path.startsWith("/how-it-works") },
  { href: "/bridge", label: "Bridge", match: (path: string) => path.startsWith("/bridge") },
];

export function Header() {
  const path = usePathname();
  const router = useRouter();
  const params = useSearchParams();
  const [query, setQuery] = useState(params.get("q") ?? "");
  const [open, setOpen] = useState(false);
  const drawerRef = useRef<HTMLDialogElement>(null);
  const searchRef = useRef<HTMLInputElement>(null);
  const titleId = useId();
  const onCoin = path.startsWith("/coin/");

  useEffect(() => {
    setQuery(params.get("q") ?? "");
  }, [params]);

  useEffect(() => {
    const drawer = drawerRef.current;
    if (!drawer) return;
    if (open && !drawer.open) drawer.showModal();
    if (!open && drawer.open) drawer.close();
  }, [open]);

  useEffect(() => {
    function onKey(event: KeyboardEvent) {
      if (event.key !== "/" || event.metaKey || event.ctrlKey || event.altKey) return;
      const target = event.target as HTMLElement | null;
      if (target && (target.tagName === "INPUT" || target.tagName === "TEXTAREA" || target.isContentEditable)) return;
      event.preventDefault();
      searchRef.current?.focus();
    }
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);

  function search(value: string) {
    setQuery(value);
    const q = value.trim();
    router.replace(q ? `/?q=${encodeURIComponent(q)}` : "/");
  }

  return (
    <header className="fixed top-0 z-50 w-full border-b border-outline-variant bg-surface-container-low/90 backdrop-blur-xl md:border-b">
      <div className="mx-auto flex h-14 max-w-[1360px] items-center justify-between gap-2 px-4 md:h-16 md:gap-space-md md:px-6">
        <div className="flex min-w-0 items-center gap-2 md:gap-space-lg">
          {onCoin ? (
            <button
              type="button"
              aria-label="Go back"
              onClick={() => router.back()}
              className="flex h-11 w-11 items-center justify-center rounded-lg text-on-surface hover:bg-surface-container-high md:hidden"
            >
              <Icon name="arrow_back_ios_new" />
            </button>
          ) : (
            <button
              type="button"
              aria-label="Open navigation menu"
              aria-expanded={open}
              aria-controls="site-drawer"
              onClick={() => setOpen(true)}
              className="flex h-11 w-11 items-center justify-center rounded-lg text-on-surface-variant hover:bg-surface-container-high hover:text-on-surface md:hidden"
            >
              <Icon name="menu" />
            </button>
          )}
          <Link href="/" className="flex min-w-0 items-center gap-space-sm">
            <Mark className="h-8 w-8" />
            <span className="truncate font-headline-sm text-headline-sm tracking-tight text-on-surface">
              {onCoin ? <span className="md:hidden">Coin</span> : null}
              <span className={onCoin ? "hidden md:inline" : ""}>Vouch</span>
            </span>
          </Link>
          <nav aria-label="Primary" className="hidden items-center gap-space-xs md:flex">
            {links.map((link) => {
              const active = link.match(path);
              return (
                <Link
                  key={link.href}
                  href={link.href}
                  aria-current={active ? "page" : undefined}
                  className={`rounded-lg px-3 py-1.5 font-body-md text-body-md transition-colors ${
                    active
                      ? "bg-surface-container-high font-medium text-on-surface"
                      : "text-on-surface-variant hover:text-on-surface"
                  }`}
                >
                  {link.label}
                </Link>
              );
            })}
          </nav>
        </div>

        <div className="flex items-center gap-2 md:gap-space-sm">
          <label className="hidden h-9 w-56 items-center rounded-lg border border-outline-variant bg-surface-container px-3 focus-within:border-primary-container sm:flex lg:w-64">
            <span className="sr-only">Search coins</span>
            <Icon name="search" className="mr-2 text-[18px] text-on-surface-variant" />
            <input
              ref={searchRef}
              value={query}
              onChange={(event) => search(event.target.value)}
              placeholder="Search coins"
              className="w-full bg-transparent font-body-sm text-body-sm text-on-surface outline-none placeholder:text-on-surface-variant"
            />
            <kbd className="ml-2 rounded bg-surface-container-high px-1.5 py-0.5 font-label-xs text-label-xs text-on-surface-variant">
              /
            </kbd>
          </label>
          <div className="hidden items-center gap-2 rounded-lg border border-outline-variant bg-surface-container px-3 lg:flex lg:h-9">
            <span className="h-2 w-2 rounded-full bg-secondary" aria-hidden="true" />
            <span className="font-mono-sm text-mono-sm text-on-surface">Elysium 99901</span>
          </div>
          <span className="rounded-lg bg-surface-container-high px-2 py-1 font-label-xs text-label-xs uppercase text-on-surface-variant lg:hidden">
            Elysium
          </span>
          <WalletButton />
          <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-primary" aria-hidden="true">
            <Icon name="person" className="text-[18px] text-on-primary" />
          </span>
        </div>
      </div>

      <dialog
        id="site-drawer"
        ref={drawerRef}
        className="drawer"
        aria-labelledby={titleId}
        onClose={() => setOpen(false)}
        onClick={(event) => {
          if (event.target === drawerRef.current) setOpen(false);
        }}
      >
        <div className="flex h-full flex-col px-5 py-5">
          <div className="flex items-center justify-between">
            <p id={titleId} className="font-headline-sm text-headline-sm">
              Menu
            </p>
            <button type="button" className="text-on-surface-variant" onClick={() => setOpen(false)} aria-label="Close menu">
              <Icon name="close" />
            </button>
          </div>
          <label className="mt-5 block">
            <span className="sr-only">Search coins</span>
            <input
              value={query}
              onChange={(event) => search(event.target.value)}
              placeholder="Search coins"
              className="h-11 w-full rounded-lg border border-outline-variant bg-surface-container px-3 font-body-md text-body-md outline-none"
            />
          </label>
          <nav aria-label="Mobile" className="mt-4 flex flex-col">
            {links.map((link) => {
              const active = link.match(path);
              return (
                <Link
                  key={link.href}
                  href={link.href}
                  aria-current={active ? "page" : undefined}
                  onClick={() => setOpen(false)}
                  className={`border-b border-outline-variant py-4 font-headline-sm text-headline-sm ${
                    active ? "text-on-surface" : "text-on-surface-variant"
                  }`}
                >
                  {link.label}
                </Link>
              );
            })}
          </nav>
        </div>
      </dialog>
    </header>
  );
}
