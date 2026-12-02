import type { Metadata } from "next";
import { CoinView } from "@/components/CoinView";
import { getCoin } from "@/lib/data";

type Props = { params: Promise<{ id: string }> };

export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { id } = await params;
  const coin = getCoin(id);
  return { title: coin ? coin.name : "Coin" };
}

export default async function Page({ params }: Props) {
  const { id } = await params;
  return <CoinView coin={getCoin(id) ?? null} />;
}
