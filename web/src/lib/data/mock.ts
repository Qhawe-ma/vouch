import { REFERENCE_NOW_MS, TOKEN_SUPPLY } from "@shared/constants";
import type { Coin, PricePoint } from "./types";

const hour = 60 * 60 * 1000;

function series(start: number, end: number, startPrice: number, endPrice: number, steps = 32): PricePoint[] {
  const points: PricePoint[] = [];
  for (let i = 0; i < steps; i++) {
    const t = i / (steps - 1);
    const wave = Math.sin(i * 0.85) * 0.035 + Math.sin(i * 0.31) * 0.02;
    const price = startPrice + (endPrice - startPrice) * t * (1 + wave * (1 - t));
    points.push({
      t: start + t * (end - start),
      price: Math.max(price, startPrice * 0.85),
    });
  }
  points[points.length - 1] = { t: end, price: endPrice };
  return points;
}

function coin(partial: Omit<Coin, "priceHype" | "prices" | "sample" | "graduated"> & { priceHype?: number; spanMs: number }): Coin {
  const priceHype = partial.marketCapHype / TOKEN_SUPPLY;
  const startPrice = (42 / TOKEN_SUPPLY) * (0.96 + (partial.symbol.charCodeAt(0) % 5) * 0.01);
  return {
    ...partial,
    sample: true,
    graduated: partial.graduationProgressBps >= 10_000,
    priceHype,
    prices: series(
      partial.poolCreatedAt,
      partial.poolCreatedAt + partial.spanMs,
      startPrice,
      priceHype,
    ),
  };
}

/**
 * Sample coins. Every number here is invented so the screens can be used
 * before an indexer exists. Stages other than Graduated are assigned by hand
 * because the plan does not define the "About to graduate" cutoff.
 */
export const MOCK_COINS: Coin[] = [
  coin({
    id: "0x1111111111111111111111111111111111110001",
    name: "Keel",
    symbol: "KEL",
    mode: "no-jeet",
    stage: "new",
    graduationProgressBps: 1840,
    marketCapHype: 71.4,
    poolCreatedAt: REFERENCE_NOW_MS - 6 * hour,
    seedHype: 29.4,
    spanMs: 6 * hour,
    locks: [
      {
        id: "kel-1",
        amount: 377_500,
        boughtAt: REFERENCE_NOW_MS - 6 * hour,
        unlockAt: REFERENCE_NOW_MS - 6 * hour + 24 * hour,
        status: "locked",
      },
      {
        id: "kel-2",
        amount: 84_200,
        boughtAt: REFERENCE_NOW_MS - 70 * 60 * 1000,
        unlockAt: REFERENCE_NOW_MS - 70 * 60 * 1000 + 24 * hour,
        status: "locked",
      },
    ],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110002",
    name: "Harbor",
    symbol: "HBR",
    mode: "plain",
    stage: "new",
    graduationProgressBps: 420,
    marketCapHype: 48.6,
    poolCreatedAt: REFERENCE_NOW_MS - 40 * 60 * 1000,
    seedHype: 6.6,
    spanMs: 40 * 60 * 1000,
    locks: [],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110003",
    name: "Nock",
    symbol: "NCK",
    mode: "no-jeet",
    stage: "new",
    graduationProgressBps: 960,
    marketCapHype: 58.2,
    poolCreatedAt: REFERENCE_NOW_MS - 2 * hour,
    seedHype: 16.1,
    spanMs: 2 * hour,
    locks: [
      {
        id: "nck-1",
        amount: 210_000,
        boughtAt: REFERENCE_NOW_MS - 2 * hour,
        unlockAt: REFERENCE_NOW_MS - 2 * hour + 24 * hour,
        status: "forfeited",
      },
      {
        id: "nck-2",
        amount: 64_000,
        boughtAt: REFERENCE_NOW_MS - 50 * 60 * 1000,
        unlockAt: REFERENCE_NOW_MS - 50 * 60 * 1000 + 24 * hour,
        status: "locked",
      },
    ],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110004",
    name: "Drift",
    symbol: "DRF",
    mode: "plain",
    stage: "new",
    graduationProgressBps: 1510,
    marketCapHype: 66.8,
    poolCreatedAt: REFERENCE_NOW_MS - 5 * hour,
    seedHype: 24.8,
    spanMs: 5 * hour,
    locks: [],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110005",
    name: "Quay",
    symbol: "QUY",
    mode: "no-jeet",
    stage: "about_to_graduate",
    graduationProgressBps: 9120,
    marketCapHype: 548,
    poolCreatedAt: REFERENCE_NOW_MS - 20 * hour,
    seedHype: 506,
    spanMs: 20 * hour,
    locks: [
      {
        id: "quy-1",
        amount: 1_240_000,
        boughtAt: REFERENCE_NOW_MS - 20 * hour,
        unlockAt: REFERENCE_NOW_MS - 20 * hour + 24 * hour,
        status: "locked",
      },
    ],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110006",
    name: "Brine",
    symbol: "BRN",
    mode: "plain",
    stage: "about_to_graduate",
    graduationProgressBps: 8360,
    marketCapHype: 461,
    poolCreatedAt: REFERENCE_NOW_MS - 18 * hour,
    seedHype: 419,
    spanMs: 18 * hour,
    locks: [],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110007",
    name: "Lumen",
    symbol: "LMN",
    mode: "no-jeet",
    stage: "graduated",
    graduationProgressBps: 10_000,
    marketCapHype: 742,
    poolCreatedAt: REFERENCE_NOW_MS - 72 * hour,
    seedHype: 700,
    spanMs: 72 * hour,
    locks: [
      {
        id: "lmn-1",
        amount: 2_400_000,
        boughtAt: REFERENCE_NOW_MS - 50 * hour,
        unlockAt: REFERENCE_NOW_MS - 50 * hour + 24 * hour,
        status: "claimable",
      },
    ],
  }),
  coin({
    id: "0x1111111111111111111111111111111111110008",
    name: "Silt",
    symbol: "SLT",
    mode: "plain",
    stage: "graduated",
    graduationProgressBps: 10_000,
    marketCapHype: 810,
    poolCreatedAt: REFERENCE_NOW_MS - 96 * hour,
    seedHype: 768,
    spanMs: 96 * hour,
    locks: [],
  }),
];
