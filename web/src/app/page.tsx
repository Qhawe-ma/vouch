import type { Metadata } from "next";
import { Suspense } from "react";
import { Explore } from "@/components/Explore";

export const metadata: Metadata = {
  title: "Coins",
};

export default function Page() {
  return (
    <Suspense fallback={<p className="text-sm text-muted">Loading coins.</p>}>
      <Explore />
    </Suspense>
  );
}
