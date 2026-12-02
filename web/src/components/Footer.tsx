import Link from "next/link";

export function Footer() {
  return (
    <footer className="mt-auto hidden w-full border-t border-outline-variant bg-surface-container-low py-8 md:block">
      <div className="mx-auto flex max-w-[1360px] flex-col items-center justify-between gap-space-md px-6 sm:flex-row">
        <span className="font-body-sm text-body-sm text-on-surface-variant">
          © 2025 Vouch on Kinetiq Elysium. All rights reserved.
        </span>
        <div className="flex items-center gap-space-lg">
          <Link href="/how-it-works" className="font-body-sm text-body-sm text-on-surface-variant hover:text-on-surface">
            How it works
          </Link>
          <Link href="/bridge" className="font-body-sm text-body-sm text-on-surface-variant hover:text-on-surface">
            Bridge
          </Link>
        </div>
      </div>
    </footer>
  );
}
