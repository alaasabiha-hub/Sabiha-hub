/** Small, deterministic robust estimator. No provider calls or side effects. */
export type WeeklyValue = { value: number | null; count: number };
export type FourWeekEstimate = {
  value: number | null;
  medianTrendDeviation: number | null;
  method: string;
  completeWeeks: number;
  activityWeeks: number;
  sourceRows: number;
};

export type WeeklyCashFlowValue = { value: number | null; count: number };
export type HorizonFlowEstimate = {
  days: 7 | 30 | 90;
  value: number | null;
  medianWeekly: number | null;
  medianAbsoluteDeviation: number | null;
  method: string;
  completeWeeks: number;
  activeWeeks: number;
  sourceRows: number;
};

/**
 * Projects a recent robust weekly run rate to bounded owner-selected horizons.
 * The trend is not extrapolated beyond the observed history; sparse or
 * malformed input is unavailable instead of being converted to zero.
 */
export function robustCashFlowHorizonEstimates(
  rows: WeeklyCashFlowValue[],
  minimumRows = 40,
): HorizonFlowEstimate[] {
  const valid = rows.every((row) => Number.isSafeInteger(row.count) &&
    row.count >= 0 && row.value !== null && Number.isFinite(row.value));
  const sourceRows = rows.reduce((sum, row) => sum + row.count, 0);
  const activeWeeks = rows.filter((row) => row.count > 0).length;
  const eligible = Number.isSafeInteger(minimumRows) && minimumRows > 0 &&
    rows.length === 12 && valid && Number.isSafeInteger(sourceRows) &&
    activeWeeks >= 8 && sourceRows >= minimumRows;
  const medianWeekly = eligible ? median(rows.map((row) => row.value!)) : null;
  const medianAbsoluteDeviation = medianWeekly === null
    ? null
    : median(rows.map((row) => Math.abs(row.value! - medianWeekly)));
  return ([7, 30, 90] as const).map((days) => ({
    days,
    value: medianWeekly === null ? null : medianWeekly * days / 7,
    medianWeekly,
    medianAbsoluteDeviation,
    method: eligible
      ? "12_complete_weeks_median_weekly_run_rate_scaled_to_days"
      : "insufficient_history",
    completeWeeks: rows.length,
    activeWeeks,
    sourceRows,
  }));
}

export function projectedKnownLiquidity(input: {
  cashBalance: number | null;
  bankBalance: number | null;
  cashCollections: number | null;
  knownOutflows: number | null;
}): number | null {
  const values = [input.cashBalance, input.bankBalance, input.cashCollections,
    input.knownOutflows];
  if (values.some((value) => value === null || !Number.isFinite(value!))) {
    return null;
  }
  const result = input.cashBalance! + input.bankBalance! +
    input.cashCollections! - input.knownOutflows!;
  return Number.isFinite(result) ? result : null;
}

export function cashFlowWhatIf(input: {
  projectedKnownLiquidity: number | null;
  expectedCashCollections: number | null;
  expectedVariableOutflow: number | null;
  collectionsChangePercent: number;
  variableExpenseChangePercent: number;
  oneOffOutflow: number;
}): number | null {
  const required = [input.projectedKnownLiquidity, input.expectedCashCollections,
    input.collectionsChangePercent, input.variableExpenseChangePercent,
    input.oneOffOutflow];
  if (required.some((value) => value === null || !Number.isFinite(value!)) ||
    input.expectedVariableOutflow !== null &&
      !Number.isFinite(input.expectedVariableOutflow) ||
    input.collectionsChangePercent < -100 || input.collectionsChangePercent > 500 ||
    input.variableExpenseChangePercent < -100 ||
      input.variableExpenseChangePercent > 500 || input.oneOffOutflow < 0) {
    return null;
  }
  const collectionsDelta = input.expectedCashCollections! *
    input.collectionsChangePercent / 100;
  const variableDelta = (input.expectedVariableOutflow ?? 0) *
    input.variableExpenseChangePercent / 100;
  const result = input.projectedKnownLiquidity! + collectionsDelta -
    variableDelta - input.oneOffOutflow;
  return Number.isFinite(result) ? result : null;
}

function median(values: number[]): number {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2
    ? sorted[middle]
    : (sorted[middle - 1] + sorted[middle]) / 2;
}

export function robustFourWeekEstimate(
  rows: WeeklyValue[],
  minimumRows = 40,
): FourWeekEstimate {
  const values = rows.map((row) => row.value);
  const valid = rows.every((row) =>
    Number.isSafeInteger(row.count) && row.count >= 0 &&
    row.value !== null && Number.isFinite(row.value)
  );
  const activityWeeks = rows.filter((row) => row.count > 0).length;
  const sourceRows = rows.reduce((sum, row) => sum + row.count, 0);
  if (
    !Number.isSafeInteger(minimumRows) || minimumRows < 1 ||
    rows.length !== 12 || !valid || !Number.isSafeInteger(sourceRows) ||
    activityWeeks < 8 ||
    sourceRows < minimumRows
  ) {
    return {
      value: null,
      medianTrendDeviation: null,
      method: "insufficient_history",
      completeWeeks: rows.length,
      activityWeeks,
      sourceRows,
    };
  }
  const y = values as number[];
  const slopes: number[] = [];
  for (let i = 0; i < y.length; i++) {
    for (let j = i + 1; j < y.length; j++) {
      slopes.push((y[j] - y[i]) / (j - i));
    }
  }
  const slope = median(slopes);
  const intercept = median(y.map((value, index) => value - slope * index));
  const medianTrendDeviation = median(
    y.map((value, index) => Math.abs(value - (intercept + slope * index))),
  );
  const predicted = [12, 13, 14, 15].reduce(
    (sum, week) => sum + intercept + slope * week,
    0,
  );
  return {
    value: Number.isFinite(predicted) ? predicted : null,
    medianTrendDeviation: Number.isFinite(medianTrendDeviation)
      ? medianTrendDeviation
      : null,
    method: "12_complete_weeks_theil_sen_4_week_linear_projection",
    completeWeeks: 12,
    activityWeeks,
    sourceRows,
  };
}

export function previousCompleteWeeks(asOf: string): Array<{
  from: string;
  to: string;
}> {
  const parsed = new Date(asOf + "T00:00:00.000Z");
  if (
    !Number.isFinite(parsed.valueOf()) ||
    parsed.toISOString().slice(0, 10) !== asOf
  ) {
    throw new Error("Invalid as-of date");
  }
  const weekStart = new Date(parsed);
  const daysSinceMonday = (weekStart.getUTCDay() + 6) % 7;
  weekStart.setUTCDate(weekStart.getUTCDate() - daysSinceMonday);
  const start = new Date(weekStart);
  start.setUTCDate(start.getUTCDate() - 84);
  return Array.from({ length: 12 }, (_, index) => {
    const from = new Date(start);
    from.setUTCDate(from.getUTCDate() + index * 7);
    const to = new Date(from);
    to.setUTCDate(to.getUTCDate() + 6);
    return {
      from: from.toISOString().slice(0, 10),
      to: to.toISOString().slice(0, 10),
    };
  });
}
