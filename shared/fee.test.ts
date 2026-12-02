import assert from "node:assert/strict";
import test from "node:test";
import { coinFeeBps, hypeFee, mulDivRoundingUp } from "./fee";

test("opening fee is 50%", () => {
  assert.equal(coinFeeBps(0), 5000);
});

test("6 hours is 3775 bps, 37.75%", () => {
  assert.equal(coinFeeBps(6 * 3600), 3775);
});

test("the plan's checkpoints", () => {
  const rows: Array<[number, number]> = [
    [1, 4796],
    [2, 4592],
    [3, 4388],
    [4, 4184],
    [8, 3367],
    [12, 2550],
    [16, 1734],
    [18, 1325],
    [20, 917],
    [23, 305],
  ];
  for (const [hours, bps] of rows) {
    assert.equal(coinFeeBps(hours * 3600), bps, `${hours}h`);
  }
});

test("24 hours and after is a flat 1%", () => {
  assert.equal(coinFeeBps(86_400), 100);
  assert.equal(coinFeeBps(86_400 * 3), 100);
});

test("one second before 24 hours stays above 1%", () => {
  assert.ok(coinFeeBps(86_399) >= 100);
});

test("1% of 1 HYPE is exactly 0.01, and 1 wei rounds up", () => {
  const ether = 10n ** 18n;
  assert.equal(hypeFee(ether, 10_000n), ether / 100n);
  assert.equal(mulDivRoundingUp(1n, 10_000n, 1_000_000n), 1n);
});
