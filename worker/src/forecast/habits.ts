import type { EventRow, WorkLocation } from '../types';
import type { ContractProfile } from '../reports/contract_types';
import { resolveRegimeForDate } from '../reports/contract_types';
import { pairShifts, truncateToMinute } from '../status';
import { formatWarsawDate } from '../reports/excel_generator';
import { getPolishHolidays } from './holidays';

export const MIN_VALID_SHIFT_SECONDS = 300; // 5 minutes (filters accidental 0m/ghost taps)
export const HISTORY_WINDOW_DAYS = 120;
export const RECENCY_HALF_LIFE_DAYS = 42;
export const CROSS_REGIME_PENALTY = 0.25;

export const PRIOR_K_WORK = 1.0;
export const PRIOR_K_HOURS = 1.5;
export const PRIOR_K_LOC = 1.0;

const COLD_START_WORK_RATE = 0.55;
const COLD_START_MEAN_HOURS = 6.0;
const COLD_START_STD_HOURS = 1.8;
const COLD_START_OFFICE_RATE = 0.25;

const MIN_FLEX_STD = 0.6;
const REGIME_CONVERGENCE_SHIFTS = 12;

export interface ShiftRecord {
  date: string; // 'YYYY-MM-DD' in Europe/Warsaw
  durationMinutes: number;
  hours: number;
  location: WorkLocation;
}

export interface DailyRecord {
  date: string; // 'YYYY-MM-DD'
  weekday: number; // 0=Mon .. 6=Sun
  hours: number;
  minutes: number;
  location: WorkLocation;
  officeHours: number;
  remoteHours: number;
  shiftCount: number;
}

export interface WeekdayHabit {
  weekday: number; // 0=Mon .. 6=Sun
  workProb: number; // 0..1
  usualHours: number;
  flexStd: number; // >= 0.6
  officeProb: number; // 0..1
}

export interface HabitModelResult {
  shifts: ShiftRecord[];
  dailyRecords: DailyRecord[];
  habitProfile: WeekdayHabit[];
  earliestOfficeDate: string | null;
  currentRegimeShiftCount: number;
  globalWorkRate: number;
  globalMeanHours: number;
  globalStdHours: number;
  globalOfficeRate: number;
}

function clamp(val: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, val));
}

function logit(p: number): number {
  const c = clamp(p, 0.01, 0.99);
  return Math.log(c / (1 - c));
}

function sigmoid(x: number): number {
  if (x >= 0) {
    const z = Math.exp(-x);
    return 1 / (1 + z);
  }
  const z = Math.exp(x);
  return z / (1 + z);
}

/** Parses 'YYYY-MM-DD' as UTC midnight epoch ms. */
export function parseYmdUtcMs(ymd: string): number {
  const [y, m, d] = ymd.split('-').map((n) => parseInt(n, 10));
  return Date.UTC(y, m - 1, d);
}

export function formatUtcMsYmd(ms: number): string {
  const dt = new Date(ms);
  const y = dt.getUTCFullYear();
  const m = String(dt.getUTCMonth() + 1).padStart(2, '0');
  const d = String(dt.getUTCDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function addDaysYmd(ymd: string, deltaDays: number): string {
  return formatUtcMsYmd(parseYmdUtcMs(ymd) + deltaDays * 86_400_000);
}

/** Returns weekday index where 0=Mon, 1=Tue, ..., 6=Sun. */
export function weekdayMon0(ymd: string): number {
  const jsDay = new Date(parseYmdUtcMs(ymd)).getUTCDay(); // 0=Sun..6=Sat
  return (jsDay + 6) % 7;
}

/**
 * Pairs D1 events chronologically, discards < 5 minute ghost taps,
 * and returns clean completed shifts in Europe/Warsaw.
 */
export function extractValidShifts(events: EventRow[]): ShiftRecord[] {
  const sorted = [...events].sort((a, b) => {
    const occDiff =
      new Date(a.occurred_at_utc).getTime() - new Date(b.occurred_at_utc).getTime();
    if (occDiff !== 0) return occDiff;
    return new Date(a.created_at_utc).getTime() - new Date(b.created_at_utc).getTime();
  });

  const shifts: ShiftRecord[] = [];
  for (const pair of pairShifts(sorted)) {
    if (pair.durationSeconds < MIN_VALID_SHIFT_SECONDS) continue;
    const inDate = truncateToMinute(pair.clockIn.occurred_at_utc);
    const date = formatWarsawDate(inDate);
    const durationMinutes = Math.floor(pair.durationSeconds / 60);
    const location: WorkLocation = pair.clockIn.location === 'in-office' ? 'in-office' : 'remote';
    shifts.push({
      date,
      durationMinutes,
      hours: durationMinutes / 60,
      location,
    });
  }
  return shifts;
}

/**
 * Aggregates multiple completed shifts on the same Warsaw calendar date
 * into a single DailyRecord.
 * Location is 'in-office' if any shift >= 2h that day was in-office, else 'remote'.
 */
export function aggregateDailyRecords(shifts: ShiftRecord[]): DailyRecord[] {
  const byDate = new Map<
    string,
    {
      minutes: number;
      officeMinutes: number;
      remoteMinutes: number;
      hasQualifyingOfficeShift: boolean;
      shiftCount: number;
    }
  >();

  for (const s of shifts) {
    const entry = byDate.get(s.date) ?? {
      minutes: 0,
      officeMinutes: 0,
      remoteMinutes: 0,
      hasQualifyingOfficeShift: false,
      shiftCount: 0,
    };
    entry.minutes += s.durationMinutes;
    entry.shiftCount += 1;
    if (s.location === 'in-office') {
      entry.officeMinutes += s.durationMinutes;
      if (s.durationMinutes >= 120) {
        entry.hasQualifyingOfficeShift = true;
      }
    } else {
      entry.remoteMinutes += s.durationMinutes;
    }
    byDate.set(s.date, entry);
  }

  return Array.from(byDate.entries())
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([date, agg]) => ({
      date,
      weekday: weekdayMon0(date),
      hours: agg.minutes / 60,
      minutes: agg.minutes,
      location: agg.hasQualifyingOfficeShift ? 'in-office' : 'remote',
      officeHours: Math.round((agg.officeMinutes / 60) * 100) / 100,
      remoteHours: Math.round((agg.remoteMinutes / 60) * 100) / 100,
      shiftCount: agg.shiftCount,
    }));
}

/**
 * Fits the recency-weighted Empirical Bayes habit model over the last 120 days
 * relative to `referenceDateYmd` (inclusive upper bound for observation).
 */
export function buildHabitModel(params: {
  events: EventRow[];
  profile: ContractProfile;
  targetMonth: string; // 'YYYY-MM'
  referenceDateYmd: string; // Typically today in Europe/Warsaw (or day before month starts)
}): HabitModelResult {
  const { events, profile, targetMonth, referenceDateYmd } = params;
  const targetRegime = resolveRegimeForDate(profile, targetMonth);
  const allShifts = extractValidShifts(events);

  const refMs = parseYmdUtcMs(referenceDateYmd);
  const windowStartYmd = addDaysYmd(referenceDateYmd, -(HISTORY_WINDOW_DAYS - 1));

  // Filter shifts strictly inside the 120-day history window ending at referenceDateYmd
  const windowShifts = allShifts.filter(
    (s) => s.date >= windowStartYmd && s.date <= referenceDateYmd
  );
  const dailyRecords = aggregateDailyRecords(windowShifts);
  const recordByDate = new Map<string, DailyRecord>();
  for (const r of dailyRecords) {
    recordByDate.set(r.date, r);
  }

  // Location Anchor Rule: only shifts on or after first recorded 'in-office' shift contribute to officeProb
  let earliestOfficeDate: string | null = null;
  for (const s of allShifts) {
    if (s.location === 'in-office') {
      if (earliestOfficeDate === null || s.date < earliestOfficeDate) {
        earliestOfficeDate = s.date;
      }
    }
  }

  // Preload Polish holidays across all years touched by history + target month
  const holidayCache = new Map<number, Map<string, string>>();
  const isHoliday = (ymd: string): boolean => {
    const year = parseInt(ymd.slice(0, 4), 10);
    let map = holidayCache.get(year);
    if (!map) {
      map = getPolishHolidays(year);
      holidayCache.set(year, map);
    }
    return map.has(ymd);
  };

  // Determine observation range: start from earliest recorded shift inside window (or windowStart if cold start)
  const effectiveStartYmd =
    dailyRecords.length > 0 && dailyRecords[0].date > windowStartYmd
      ? dailyRecords[0].date
      : windowStartYmd;

  // Per-weekday weighted accumulators
  const wTotal = new Float64Array(7);
  const wWorked = new Float64Array(7);
  const wHoursSum = new Float64Array(7);
  const lwTotal = new Float64Array(7);
  const lwOffice = new Float64Array(7);
  const dayWeights: Array<{ wd: number; hours: number; weight: number }> = [];

  let sumWAll = 0;
  let sumWWorkedAll = 0;
  let sumWHoursAll = 0;
  let sumLWAll = 0;
  let sumLWOfficeAll = 0;

  let currentRegimeShiftCount = 0;
  const monthTotalsByRegime = new Map<string, { hours: number; regimeMonthlyHours: number }>();

  for (const s of windowShifts) {
    const r = resolveRegimeForDate(profile, s.date);
    if (r.monthlyHours === targetRegime.monthlyHours) {
      currentRegimeShiftCount += 1;
    }
    const mKey = s.date.slice(0, 7);
    const mt = monthTotalsByRegime.get(mKey) ?? {
      hours: 0,
      regimeMonthlyHours: r.monthlyHours,
    };
    mt.hours += s.hours;
    monthTotalsByRegime.set(mKey, mt);
  }

  for (let dYmd = effectiveStartYmd; dYmd <= referenceDateYmd; dYmd = addDaysYmd(dYmd, 1)) {
    const rec = recordByDate.get(dYmd);
    // Exclude unworked Polish public holidays from denominator so holiday breaks don't distort weekday rates
    if (!rec && isHoliday(dYmd)) continue;

    const daysAgo = Math.max(0, Math.round((refMs - parseYmdUtcMs(dYmd)) / 86_400_000));
    const dayRegime = resolveRegimeForDate(profile, dYmd);
    const regimeFactor =
      dayRegime.monthlyHours === targetRegime.monthlyHours ? 1.0 : CROSS_REGIME_PENALTY;
    const recencyWeight = Math.pow(0.5, daysAgo / RECENCY_HALF_LIFE_DAYS);
    const weight = recencyWeight * regimeFactor;
    const wd = weekdayMon0(dYmd);

    wTotal[wd] += weight;
    sumWAll += weight;

    if (rec) {
      wWorked[wd] += weight;
      wHoursSum[wd] += weight * rec.hours;
      sumWWorkedAll += weight;
      sumWHoursAll += weight * rec.hours;
      dayWeights.push({ wd, hours: rec.hours, weight });

      if (earliestOfficeDate !== null && dYmd >= earliestOfficeDate) {
        lwTotal[wd] += recencyWeight;
        sumLWAll += recencyWeight;
        if (rec.location === 'in-office') {
          lwOffice[wd] += recencyWeight;
          sumLWOfficeAll += recencyWeight;
        }
      }
    }
  }

  // Cold-start fallback when fewer than 5 valid shifts exist
  const isColdStart = windowShifts.length < 5 || sumWWorkedAll <= 0;
  const globalWorkRate = isColdStart
    ? COLD_START_WORK_RATE
    : clamp(sumWWorkedAll / Math.max(sumWAll, 1e-6), 0.05, 0.95);
  const globalMeanHours = isColdStart
    ? COLD_START_MEAN_HOURS
    : clamp(sumWHoursAll / sumWWorkedAll, 2.0, 9.0);

  let globalVarHours = COLD_START_STD_HOURS * COLD_START_STD_HOURS;
  if (!isColdStart) {
    let ssAll = 0;
    for (const item of dayWeights) {
      const diff = item.hours - globalMeanHours;
      ssAll += item.weight * diff * diff;
    }
    globalVarHours = Math.max(MIN_FLEX_STD * MIN_FLEX_STD, ssAll / sumWWorkedAll);
  }
  const globalStdHours = Math.sqrt(globalVarHours);

  const globalOfficeRate =
    sumLWAll > 0 ? clamp(sumLWOfficeAll / sumLWAll, 0.02, 0.95) : COLD_START_OFFICE_RATE;

  // Per-weekday Empirical Bayes posteriors
  const habitProfile: WeekdayHabit[] = [];
  for (let wd = 0; wd < 7; wd++) {
    const workProb =
      (wWorked[wd] + PRIOR_K_WORK * globalWorkRate) / (wTotal[wd] + PRIOR_K_WORK);
    const obsMean = wWorked[wd] > 0 ? wHoursSum[wd] / wWorked[wd] : globalMeanHours;
    const meanHours =
      (wWorked[wd] * obsMean + PRIOR_K_HOURS * globalMeanHours) /
      (wWorked[wd] + PRIOR_K_HOURS);

    let obsWeightedSS = 0;
    for (const item of dayWeights) {
      if (item.wd === wd) {
        const diff = item.hours - obsMean;
        obsWeightedSS += item.weight * diff * diff;
      }
    }
    const varHours =
      (obsWeightedSS + PRIOR_K_HOURS * globalVarHours) / (wWorked[wd] + PRIOR_K_HOURS);
    const flexStd = Math.max(MIN_FLEX_STD, Math.sqrt(varHours));

    const officeProb =
      (lwOffice[wd] + PRIOR_K_LOC * globalOfficeRate) / (lwTotal[wd] + PRIOR_K_LOC);

    habitProfile.push({
      weekday: wd,
      workProb: clamp(workProb, 0.01, 0.99),
      usualHours: Number(clamp(meanHours, 1.5, 9.5).toFixed(3)),
      flexStd: Number(flexStd.toFixed(3)),
      officeProb: clamp(officeProb, 0.0, 1.0),
    });
  }

  // Cross-regime volume scaling (pre-convergence)
  const historicalRegimeHours: number[] = [];
  for (const mt of monthTotalsByRegime.values()) {
    if (mt.regimeMonthlyHours !== targetRegime.monthlyHours) {
      historicalRegimeHours.push(mt.regimeMonthlyHours);
    }
  }
  const historicalTypicalMonthHours =
    historicalRegimeHours.length > 0
      ? historicalRegimeHours.reduce((a, b) => a + b, 0) / historicalRegimeHours.length
      : targetRegime.monthlyHours;

  const alpha = Math.min(1, currentRegimeShiftCount / REGIME_CONVERGENCE_SHIFTS);
  if (alpha < 1 && targetRegime.monthlyHours > historicalTypicalMonthHours) {
    const targetMonthlyDays = clamp(Math.round(targetRegime.monthlyHours / 6.5), 10, 21);
    const [tYear, tMonth] = targetMonth.split('-').map((n) => parseInt(n, 10));
    const daysInTargetMonth = new Date(Date.UTC(tYear, tMonth, 0)).getUTCDate();
    const targetHolidays = getPolishHolidays(tYear);

    const wdCounts = new Array<number>(7).fill(0);
    for (let day = 1; day <= daysInTargetMonth; day++) {
      const ymd = `${tYear}-${String(tMonth).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
      if (targetHolidays.has(ymd)) continue;
      wdCounts[weekdayMon0(ymd)] += 1;
    }

    const baseLogits = habitProfile.map((h) => logit(h.workProb));
    let lo = -10;
    let hi = 10;
    for (let iter = 0; iter < 40; iter++) {
      const mid = (lo + hi) / 2;
      let expectedDays = 0;
      for (let wd = 0; wd < 7; wd++) {
        expectedDays += wdCounts[wd] * sigmoid(baseLogits[wd] + mid);
      }
      if (expectedDays < targetMonthlyDays) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    const delta = (lo + hi) / 2;

    for (let wd = 0; wd < 7; wd++) {
      const rawP = habitProfile[wd].workProb;
      const shiftedP = sigmoid(baseLogits[wd] + delta);
      habitProfile[wd].workProb = clamp(alpha * rawP + (1 - alpha) * shiftedP, 0.01, 0.99);
    }

    // Scale usualHours gently toward targetRegime avg shift length (preserving relative weekday shape)
    // so pre-convergence 120h forecasts target ~18-19 days instead of packing 22 short shifts.
    const desiredAvgHours = targetRegime.monthlyHours / targetMonthlyDays;
    if (desiredAvgHours > globalMeanHours) {
      const hoursRatio = clamp(desiredAvgHours / globalMeanHours, 1.0, 1.6);
      for (let wd = 0; wd < 7; wd++) {
        const rawH = habitProfile[wd].usualHours;
        const scaledH = clamp(rawH * hoursRatio, 2.0, 9.0);
        habitProfile[wd].usualHours = Number(
          (alpha * rawH + (1 - alpha) * scaledH).toFixed(3)
        );
      }
    }
  }

  return {
    shifts: windowShifts,
    dailyRecords,
    habitProfile,
    earliestOfficeDate,
    currentRegimeShiftCount,
    globalWorkRate: Number(globalWorkRate.toFixed(4)),
    globalMeanHours: Number(globalMeanHours.toFixed(3)),
    globalStdHours: Number(globalStdHours.toFixed(3)),
    globalOfficeRate: Number(globalOfficeRate.toFixed(4)),
  };
}
