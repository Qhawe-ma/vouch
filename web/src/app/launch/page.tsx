import type { Metadata } from "next";
import { LaunchForm } from "@/components/LaunchForm";

export const metadata: Metadata = {
  title: "Launch",
};

export default function Page() {
  return <LaunchForm />;
}
