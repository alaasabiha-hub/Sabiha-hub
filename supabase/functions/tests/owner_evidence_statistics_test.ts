import {
  cashFlowWhatIf,
  previousCompleteWeeks,
  projectedKnownLiquidity,
  robustCashFlowHorizonEstimates,
  robustFourWeekEstimate,
} from "../owner-evidence-advisor/statistics.ts";

Deno.test("statistical estimate uses Theil-Sen slope and a fixed four-week horizon", () => {
  const rows = Array.from({ length: 12 }, (_, index) => ({
    value: 100 + index * 10,
    count: 4,
  }));
  const result = robustFourWeekEstimate(rows);
  assert(result.value === 940);
  assert(result.medianTrendDeviation === 0);
  assert(
    result.method === "12_complete_weeks_theil_sen_4_week_linear_projection",
  );
});

Deno.test("statistical estimate fails closed when history, activity or volume is sparse", () => {
  const rows = Array.from({ length: 12 }, (_, index) => ({
    value: 100 + index,
    count: index < 7 ? 0 : 5,
  }));
  assert(robustFourWeekEstimate(rows).value === null);
  assert(robustFourWeekEstimate(rows).medianTrendDeviation === null);
  assert(robustFourWeekEstimate(rows.slice(0, 11)).value === null);
  const eightActiveWeeks = Array.from({ length: 12 }, (_, index) => ({
    value: 10 + index,
    count: index < 4 ? 0 : 2,
  }));
  assert(robustFourWeekEstimate(eightActiveWeeks, 10).value !== null);
  assert(
    robustFourWeekEstimate(rows.map((row, index) => ({
      ...row,
      value: index === 3 ? null : row.value,
    }))).value === null,
  );
});

Deno.test("training windows are the 12 complete ISO weeks before the selected week", () => {
  const weeks = previousCompleteWeeks("2026-11-24");
  assert(weeks.length === 12);
  assert(weeks[0].from === "2026-08-31" && weeks[0].to === "2026-09-06");
  assert(weeks[11].from === "2026-11-16" && weeks[11].to === "2026-11-22");
});

Deno.test("invalid as-of dates are rejected", () => {
  let rejected = false;
  try {
    previousCompleteWeeks("2026-02-30");
  } catch {
    rejected = true;
  }
  assert(rejected);
});

Deno.test("forecast fails closed for invalid row counts or minimum volume", () => {
  const base = Array.from({ length: 12 }, (_, index) => ({
    value: 100 + index,
    count: 4,
  }));
  for (const invalid of [
    base.map((row, index) => ({ ...row, count: index === 0 ? -1 : row.count })),
    base.map((row, index) => ({ ...row, count: index === 0 ? 1.5 : row.count })),
    base.map((row) => ({ ...row, count: Number.MAX_SAFE_INTEGER })),
  ]) {
    const estimate = robustFourWeekEstimate(invalid);
    assert(estimate.value === null);
    assert(estimate.medianTrendDeviation === null);
    assert(estimate.method === "insufficient_history");
  }
  assert(robustFourWeekEstimate(base, -1).value === null);
  assert(robustFourWeekEstimate(base, 1.5).value === null);
});

Deno.test("cash-flow forecast uses robust synthetic 12-week history at 7/30/90 days", () => {
  const rows = Array.from({ length: 12 }, (_, index) => ({
    value: index === 11 ? 9000 : 100,
    count: 4,
  }));
  const estimates = robustCashFlowHorizonEstimates(rows);
  assert(estimates.length === 3);
  assert(estimates[0].days === 7 && estimates[0].value === 100);
  assert(estimates[1].days === 30 && Math.abs(estimates[1].value! - 3000 / 7) < 1e-9);
  assert(estimates[2].days === 90 && Math.abs(estimates[2].value! - 9000 / 7) < 1e-9);
  assert(estimates.every((estimate) => estimate.method.includes("median_weekly")));
  assert(estimates[0].medianAbsoluteDeviation === 0);
});

Deno.test("cash-flow forecast withholds all horizons when history is sparse or invalid", () => {
  const rows = Array.from({ length: 12 }, (_, index) => ({
    value: 100,
    count: index < 5 ? 0 : 5,
  }));
  assert(robustCashFlowHorizonEstimates(rows).every((row) => row.value === null));
  assert(robustCashFlowHorizonEstimates(rows.slice(0, 11)).every((row) => row.value === null));
  assert(robustCashFlowHorizonEstimates(rows.map((row, index) => ({
    ...row,
    value: index === 0 ? null : row.value,
  }))).every((row) => row.value === null));
});

Deno.test("known liquidity warning and what-if calculations require real finite bases", () => {
  const projected = projectedKnownLiquidity({
    cashBalance: 500,
    bankBalance: 1000,
    cashCollections: 250,
    knownOutflows: 2000,
  });
  assert(projected === -250);
  assert(projectedKnownLiquidity({
    cashBalance: 500,
    bankBalance: null,
    cashCollections: 250,
    knownOutflows: 2000,
  }) === null);
  assert(cashFlowWhatIf({
    projectedKnownLiquidity: projected,
    expectedCashCollections: 250,
    expectedVariableOutflow: 80,
    collectionsChangePercent: 10,
    variableExpenseChangePercent: 25,
    oneOffOutflow: 50,
  }) === -295);
  assert(cashFlowWhatIf({
    projectedKnownLiquidity: null,
    expectedCashCollections: 250,
    expectedVariableOutflow: 80,
    collectionsChangePercent: 10,
    variableExpenseChangePercent: 25,
    oneOffOutflow: 50,
  }) === null);
});

function assert(value: unknown): asserts value {
  if (!value) throw Error("Assertion failed");
}
