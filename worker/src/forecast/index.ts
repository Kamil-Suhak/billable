import type { D1Database, R2Bucket } from '@cloudflare/workers-types';
import type {
  EventRow,
  MonthlyPlanRow,
  PlannedShiftItem,
  WorkLocation,
  WorkStateRow,
} from '../types';
import type { ContractProfile } from '../reports/contract_types';
import { isValidYmd, resolveRegimeForDate } from '../reports/contract_types';
import { AppError } from '../errors';
import { truncateToMinute, getWarsawDateComponents } from '../status';
import { getContractProfile, fetchEventsForRange } from '../reports/report_service';
import { getPolishHolidays } from './holidays';
import {
  addDaysYmd,
  buildHabitModel,
  extractValidShifts,
  HISTORY_WINDOW_DAYS,
  weekdayMon0,
  type WeekdayHabit,
} from './habits';
import {
  optimizeSchedule,
  type CandidateDay,
  type ForecastStrategy,
  type ProposedShift,
} from './optimizer';
import { runPaceSimulation } from './simulator';

export const MAX_ZALACZNIK_DAYS = 23;
const VALID_STRATEGIES = new Set<ForecastStrategy>(['habit', 'frontload', 'compact']);
const MONTH_REGEX = /^\d{4}-(0[1-9]|1[0-2])$/;

export interface ForecastMonthRequest {
  month: string; // 'YYYY-MM'
  strategy: ForecastStrategy;
  roundingMinutes: 30 | 60;
  excludedDates: string[];
  pinnedShifts: Record<string, number>;
}

export interface SaveMonthlyPlanRequest extends ForecastMonthRequest {
  baselinePlan: PlannedShiftItem[];
  submittedAtUtc?: string | null;
}

export interface ForecastSummary {
  goalMinutes: number;
  recordedMinutes: number;
  activeShiftProjectedMinutes: number;
  plannedMinutes: number;
  totalMinutes: number;
  recordedUniqueDays: number;
  plannedNewDays: number;
  maxZalacznikDays: number;
  isFeasible: boolean;
  infeasibleReason: string | null;
  parityAdjustedDate: string | null;
  goalHitProbability: number;
  projectedFinishDate: string | null;
  unconstrainedP50Hours: number;
}

export interface ForecastTodayContext {
  date: string;
  hasCompletedShift: boolean;
  hasActiveShift: boolean;
  plannerStartsFrom: string;
}

export interface ForecastDayResponse {
  date: string;
  weekday: number;
  state: 'auto' | 'pinned' | 'excluded';
  minutes: number;
  suggestedLocation: WorkLocation;
  locationConfidence: number;
  usualHours: number;
  isHoliday: boolean;
  holidayName: string | null;
}

export interface ForecastMonthResponse {
  month: string;
  regime: {
    id: string;
    effectiveFrom: string;
    monthlyHours: number;
    hourlyRatePln: number;
    label?: string;
  };
  summary: ForecastSummary;
  todayContext: ForecastTodayContext;
  days: ForecastDayResponse[];
  habitProfile: WeekdayHabit[];
}

export interface SavedMonthlyPlan {
  month: string;
  strategy: ForecastStrategy;
  roundingMinutes: 30 | 60;
  excludedDates: string[];
  pinnedShifts: Record<string, number>;
  baselinePlan: PlannedShiftItem[];
  submittedAtUtc: string | null;
  updatedAtUtc: string;
}

export interface WidgetUpcomingDay {
  date: string;
  dow: string;
  minutes: number;
  location: WorkLocation | null;
  status: 'completed' | 'active' | 'planned' | 'off' | 'holiday';
}

export interface ForecastWidgetResponse {
  month: string;
  state: 'clocked_in' | 'clocked_out';
  recordedMinutes: number;
  goalMinutes: number;
  recordedUniqueDays: number;
  maxZalacznikDays: number;
  goalHitProbability: number;
  projectedFinishDate: string | null;
  planDriftMinutes: number;
  nextShift: {
    date: string;
    label: string;
    minutes: number;
    location: WorkLocation;
    state: 'auto' | 'pinned';
  } | null;
  upcomingWeek: WidgetUpcomingDay[];
  generatedAtUtc: string;
}

const DOW_SHORT = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const MONTH_SHORT = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

export function formatShortDayLabel(ymd: string): string {
  const wd = weekdayMon0(ymd);
  const monthIdx = parseInt(ymd.slice(5, 7), 10) - 1;
  const day = parseInt(ymd.slice(8, 10), 10);
  return `${DOW_SHORT[wd]}, ${MONTH_SHORT[monthIdx]} ${day}`;
}

export function validateMonthKey(month: string): string {
  const trimmed = month.trim();
  if (!MONTH_REGEX.test(trimmed)) {
    throw new AppError(
      'VALIDATION_ERROR',
      'month must be in YYYY-MM format.',
      400
    );
  }
  return trimmed;
}

function validateExcludedDates(raw: unknown): string[] {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) {
    throw new AppError('VALIDATION_ERROR', 'excludedDates must be an array of YYYY-MM-DD strings.', 400);
  }
  const unique = new Set<string>();
  for (const item of raw) {
    if (typeof item !== 'string' || !isValidYmd(item.trim())) {
      throw new AppError(
        'VALIDATION_ERROR',
        'Each excludedDates entry must be a valid YYYY-MM-DD date.',
        400
      );
    }
    unique.add(item.trim());
  }
  return Array.from(unique).sort((a, b) => a.localeCompare(b));
}

function validatePinnedShifts(raw: unknown): Record<string, number> {
  if (raw === undefined || raw === null) return {};
  if (typeof raw !== 'object' || Array.isArray(raw)) {
    throw new AppError(
      'VALIDATION_ERROR',
      'pinnedShifts must be an object mapping YYYY-MM-DD to integer minutes.',
      400
    );
  }
  const result: Record<string, number> = {};
  for (const [key, val] of Object.entries(raw as Record<string, unknown>)) {
    if (!isValidYmd(key)) {
      throw new AppError(
        'VALIDATION_ERROR',
        `Invalid pinnedShifts date key: "${key}".`,
        400
      );
    }
    if (
      typeof val !== 'number' ||
      !Number.isInteger(val) ||
      val < 0 ||
      val > 1440
    ) {
      throw new AppError(
        'VALIDATION_ERROR',
        `pinnedShifts["${key}"] must be an integer between 0 and 1440.`,
        400
      );
    }
    if (val > 0) {
      result[key] = val;
    }
  }
  return result;
}

function validateBaselinePlan(raw: unknown): PlannedShiftItem[] {
  if (raw === undefined || raw === null) return [];
  if (!Array.isArray(raw)) {
    throw new AppError('VALIDATION_ERROR', 'baselinePlan must be an array.', 400);
  }
  const items: PlannedShiftItem[] = [];
  for (const entry of raw) {
    if (!entry || typeof entry !== 'object') {
      throw new AppError('VALIDATION_ERROR', 'Each baselinePlan entry must be an object.', 400);
    }
    const { date, durationMinutes, minutes } = entry as Record<string, unknown>;
    const effectiveMins = durationMinutes ?? minutes;
    if (typeof date !== 'string' || !isValidYmd(date.trim())) {
      throw new AppError('VALIDATION_ERROR', 'Each baselinePlan date must be YYYY-MM-DD.', 400);
    }
    if (
      typeof effectiveMins !== 'number' ||
      !Number.isInteger(effectiveMins) ||
      effectiveMins < 0 ||
      effectiveMins > 1440
    ) {
      throw new AppError(
        'VALIDATION_ERROR',
        'Each baselinePlan durationMinutes must be an integer between 0 and 1440.',
        400
      );
    }
    if (effectiveMins > 0) {
      items.push({ date: date.trim(), durationMinutes: effectiveMins });
    }
  }
  return items;
}

export function validateForecastRequest(body: unknown): ForecastMonthRequest {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new AppError('VALIDATION_ERROR', 'Request body must be a JSON object.', 400);
  }
  const rec = body as Record<string, unknown>;
  if (typeof rec.month !== 'string') {
    throw new AppError('VALIDATION_ERROR', 'month is required in YYYY-MM format.', 400);
  }
  const month = validateMonthKey(rec.month);

  const strategyRaw = rec.strategy ?? 'habit';
  if (typeof strategyRaw !== 'string' || !VALID_STRATEGIES.has(strategyRaw as ForecastStrategy)) {
    throw new AppError(
      'VALIDATION_ERROR',
      'strategy must be one of: habit, frontload, compact.',
      400
    );
  }

  const roundingRaw = rec.roundingMinutes ?? 60;
  if (roundingRaw !== 30 && roundingRaw !== 60) {
    throw new AppError(
      'VALIDATION_ERROR',
      'roundingMinutes must be 30 or 60.',
      400
    );
  }

  return {
    month,
    strategy: strategyRaw as ForecastStrategy,
    roundingMinutes: roundingRaw,
    excludedDates: validateExcludedDates(rec.excludedDates),
    pinnedShifts: validatePinnedShifts(rec.pinnedShifts),
  };
}

export function validateSavePlanRequest(
  monthParam: string,
  body: unknown
): SaveMonthlyPlanRequest {
  const month = validateMonthKey(monthParam);
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new AppError('VALIDATION_ERROR', 'Request body must be a JSON object.', 400);
  }
  const rec = body as Record<string, unknown>;
  const base = validateForecastRequest({ ...rec, month });
  const baselinePlan = validateBaselinePlan(rec.baselinePlan);
  const submittedAtUtc =
    typeof rec.submittedAtUtc === 'string' && rec.submittedAtUtc.trim().length > 0
      ? rec.submittedAtUtc.trim()
      : null;

  return {
    ...base,
    baselinePlan,
    submittedAtUtc,
  };
}

function getDefaultProfile(): ContractProfile {
  return {
    contractorName: '',
    contractDate: '',
    hourlyRatePln: 0,
    monthlyHours: 80,
    issuePlace: 'Mielec',
  };
}

function rowToSavedPlan(row: MonthlyPlanRow): SavedMonthlyPlan {
  let excludedDates: string[] = [];
  let pinnedShifts: Record<string, number> = {};
  let baselinePlan: PlannedShiftItem[] = [];
  try {
    excludedDates = JSON.parse(row.excluded_dates_json) as string[];
  } catch {
    excludedDates = [];
  }
  try {
    pinnedShifts = JSON.parse(row.pinned_shifts_json) as Record<string, number>;
  } catch {
    pinnedShifts = {};
  }
  try {
    baselinePlan = JSON.parse(row.baseline_plan_json) as PlannedShiftItem[];
  } catch {
    baselinePlan = [];
  }

  return {
    month: row.month_key,
    strategy: row.strategy,
    roundingMinutes: row.rounding_minutes === 30 ? 30 : 60,
    excludedDates,
    pinnedShifts,
    baselinePlan,
    submittedAtUtc: row.submitted_at_utc,
    updatedAtUtc: row.updated_at_utc,
  };
}

export async function getMonthlyPlan(
  db: D1Database,
  userId: string,
  monthKey: string
): Promise<SavedMonthlyPlan | null> {
  const row = await db
    .prepare(
      `SELECT user_id, month_key, strategy, rounding_minutes, excluded_dates_json,
              pinned_shifts_json, baseline_plan_json, submitted_at_utc, updated_at_utc
       FROM monthly_plans
       WHERE user_id = ? AND month_key = ?`
    )
    .bind(userId, monthKey)
    .first<MonthlyPlanRow>();

  return row ? rowToSavedPlan(row) : null;
}

export async function saveMonthlyPlan(
  db: D1Database,
  bucket: R2Bucket | undefined,
  userId: string,
  req: SaveMonthlyPlanRequest,
  now: Date = new Date()
): Promise<ForecastMonthResponse> {
  // Compute baseline from freshly solved forecast if caller didn't supply one
  const preview = await computeMonthForecast({
    db,
    bucket,
    userId,
    req,
    now,
  });

  const baselinePlan: PlannedShiftItem[] =
    req.baselinePlan.length > 0
      ? req.baselinePlan
      : preview.days
          .filter((d) => d.minutes > 0 && d.state !== 'excluded')
          .map((d) => ({ date: d.date, durationMinutes: d.minutes }));

  const nowIso = now.toISOString();

  await db
    .prepare(
      `INSERT INTO monthly_plans (
         user_id, month_key, strategy, rounding_minutes,
         excluded_dates_json, pinned_shifts_json, baseline_plan_json,
         submitted_at_utc, updated_at_utc
       ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(user_id, month_key) DO UPDATE SET
         strategy = excluded.strategy,
         rounding_minutes = excluded.rounding_minutes,
         excluded_dates_json = excluded.excluded_dates_json,
         pinned_shifts_json = excluded.pinned_shifts_json,
         baseline_plan_json = excluded.baseline_plan_json,
         submitted_at_utc = COALESCE(excluded.submitted_at_utc, monthly_plans.submitted_at_utc),
         updated_at_utc = excluded.updated_at_utc`
    )
    .bind(
      userId,
      req.month,
      req.strategy,
      req.roundingMinutes,
      JSON.stringify(req.excludedDates),
      JSON.stringify(req.pinnedShifts),
      JSON.stringify(baselinePlan),
      req.submittedAtUtc ?? null,
      nowIso
    )
    .run();

  return preview;
}

/**
 * Pure forecast computation over already-loaded events, work_state, and ContractProfile.
 * Used directly by API handlers AND by real-data regression tests without needing D1.
 */
export function computeForecastFromData(params: {
  events: EventRow[];
  workState: WorkStateRow | null;
  profile: ContractProfile;
  req: ForecastMonthRequest;
  now: Date;
}): ForecastMonthResponse {
  const { events, workState, profile, req, now } = params;
  const { month, strategy, roundingMinutes } = req;

  const targetRegime = resolveRegimeForDate(profile, month);
  const goalMinutes = Math.round(targetRegime.monthlyHours * 60);

  const { dateString: todayWarsaw, monthString: currentWarsawMonth } =
    getWarsawDateComponents(now);

  // Use events up to today as the habit observation window (or day before future month)
  const habitRefDate =
    month > currentWarsawMonth ? todayWarsaw : todayWarsaw;

  const habitModel = buildHabitModel({
    events,
    profile,
    targetMonth: month,
    referenceDateYmd: habitRefDate,
  });

  // Extract valid completed shifts inside target month
  const allValidShifts = extractValidShifts(events);
  const monthShifts = allValidShifts.filter((s) => s.date.slice(0, 7) === month);
  const recordedMinutes = monthShifts.reduce((acc, s) => acc + s.durationMinutes, 0);
  const recordedDates = new Set(monthShifts.map((s) => s.date));

  const hasCompletedShiftToday =
    month === currentWarsawMonth && recordedDates.has(todayWarsaw);

  // Account for active shift if currently clocked in during target month
  let hasActiveShift = false;
  let activeShiftProjectedMinutes = 0;
  let activeShiftDate: string | null = null;
  if (workState && workState.state === 'clocked_in' && workState.active_since_utc) {
    const activeStart = truncateToMinute(workState.active_since_utc);
    const { dateString: actDate, monthString: actMonth } = getWarsawDateComponents(activeStart);
    if (actDate === todayWarsaw) {
      hasActiveShift = true;
    }
    if (actMonth === month) {
      activeShiftDate = actDate;
      const nowMin = truncateToMinute(now);
      const elapsedMins = Math.max(
        0,
        Math.floor((nowMin.getTime() - activeStart.getTime()) / 60_000)
      );
      if (workState.target_clock_out_utc) {
        const targetEnd = truncateToMinute(workState.target_clock_out_utc);
        const targetMins = Math.max(
          0,
          Math.floor((targetEnd.getTime() - activeStart.getTime()) / 60_000)
        );
        activeShiftProjectedMinutes = Math.max(elapsedMins, targetMins);
      } else {
        activeShiftProjectedMinutes = elapsedMins;
      }
    }
  }

  const allOccupiedDates = new Set(recordedDates);
  if (activeShiftDate) {
    allOccupiedDates.add(activeShiftDate);
  }
  const recordedUniqueDays = allOccupiedDates.size;

  // Determine month bounds and plannerStartsFrom
  const [tYear, tMonth] = month.split('-').map((n) => parseInt(n, 10));
  const daysInMonth = new Date(Date.UTC(tYear, tMonth, 0)).getUTCDate();
  const monthStartYmd = `${month}-01`;
  const monthEndYmd = `${month}-${String(daysInMonth).padStart(2, '0')}`;

  let plannerStartsFrom: string;
  if (month < currentWarsawMonth) {
    plannerStartsFrom = addDaysYmd(monthEndYmd, 1); // Past month: no future planning days
  } else if (month > currentWarsawMonth) {
    plannerStartsFrom = monthStartYmd;
  } else {
    plannerStartsFrom =
      hasCompletedShiftToday || hasActiveShift
        ? addDaysYmd(todayWarsaw, 1)
        : todayWarsaw;
  }

  const holidays = getPolishHolidays(tYear);
  const excludedSet = new Set(req.excludedDates);

  // Filter pinned shifts strictly to [plannerStartsFrom, monthEndYmd] so we never double-count today/past
  const effectivePinned: Record<string, number> = {};
  for (const [date, mins] of Object.entries(req.pinnedShifts)) {
    if (
      date.slice(0, 7) === month &&
      date >= plannerStartsFrom &&
      date <= monthEndYmd &&
      mins > 0
    ) {
      effectivePinned[date] = mins;
    }
  }

  const pinnedDates = Object.keys(effectivePinned);
  const pinnedMinutes = pinnedDates.reduce((acc, d) => acc + effectivePinned[d], 0);
  const pinnedNewDays = pinnedDates.filter((d) => !allOccupiedDates.has(d)).length;

  const remainingMinutes =
    goalMinutes - recordedMinutes - activeShiftProjectedMinutes - pinnedMinutes;
  const maxNewDays = Math.max(0, MAX_ZALACZNIK_DAYS - recordedUniqueDays - pinnedNewDays);

  // Build candidate pool for remaining dates in [plannerStartsFrom, monthEndYmd]
  const autoCandidates: CandidateDay[] = [];
  const allMonthRemainingDates: string[] = [];
  for (let dYmd = plannerStartsFrom; dYmd <= monthEndYmd; dYmd = addDaysYmd(dYmd, 1)) {
    allMonthRemainingDates.push(dYmd);
    if (Object.prototype.hasOwnProperty.call(effectivePinned, dYmd)) continue;

    const holidayName = holidays.get(dYmd);
    const isHoliday = Boolean(holidayName);
    if (isHoliday || excludedSet.has(dYmd)) continue;

    const wd = weekdayMon0(dYmd);
    const habit = habitModel.habitProfile[wd];
    autoCandidates.push({
      date: dYmd,
      weekday: wd,
      isHoliday: false,
      workProb: habit.workProb,
      usualHours: habit.usualHours,
      flexStd: habit.flexStd,
      officeProb: habit.officeProb,
    });
  }

  const optResult = optimizeSchedule({
    candidates: autoCandidates,
    remainingMinutes,
    maxNewDays,
    strategy,
    roundingMinutes,
  });

  const proposedByDate = new Map<string, ProposedShift>();
  for (const s of optResult.shifts) {
    proposedByDate.set(s.date, s);
  }

  // Merge all remaining days (auto, pinned, excluded, holiday) in chronological order
  const days: ForecastDayResponse[] = allMonthRemainingDates.map((dYmd) => {
    const wd = weekdayMon0(dYmd);
    const habit = habitModel.habitProfile[wd];
    const holidayName = holidays.get(dYmd) ?? null;
    const isHoliday = holidayName !== null;
    const isOffice = habit.officeProb >= 0.5;
    const suggestedLocation: WorkLocation = isOffice ? 'in-office' : 'remote';
    const locationConfidence = Number(
      (isOffice ? habit.officeProb : 1 - habit.officeProb).toFixed(3)
    );

    if (Object.prototype.hasOwnProperty.call(effectivePinned, dYmd)) {
      return {
        date: dYmd,
        weekday: wd,
        state: 'pinned',
        minutes: effectivePinned[dYmd],
        suggestedLocation,
        locationConfidence,
        usualHours: habit.usualHours,
        isHoliday,
        holidayName,
      };
    }

    if (isHoliday || excludedSet.has(dYmd)) {
      return {
        date: dYmd,
        weekday: wd,
        state: 'excluded',
        minutes: 0,
        suggestedLocation,
        locationConfidence,
        usualHours: habit.usualHours,
        isHoliday,
        holidayName,
      };
    }

    const prop = proposedByDate.get(dYmd);
    return {
      date: dYmd,
      weekday: wd,
      state: 'auto',
      minutes: prop?.minutes ?? 0,
      suggestedLocation: prop?.suggestedLocation ?? suggestedLocation,
      locationConfidence: prop?.locationConfidence ?? locationConfidence,
      usualHours: habit.usualHours,
      isHoliday: false,
      holidayName: null,
    };
  });

  const plannedMinutes = days.reduce(
    (acc, d) => acc + (d.state === 'excluded' ? 0 : d.minutes),
    0
  );
  const plannedNewDays = days.filter(
    (d) => d.state !== 'excluded' && d.minutes > 0 && !allOccupiedDates.has(d.date)
  ).length;
  const totalMinutes = recordedMinutes + activeShiftProjectedMinutes + plannedMinutes;

  const sim = runPaceSimulation({
    candidates: autoCandidates,
    pinnedShifts: effectivePinned,
    startMinutes: recordedMinutes + activeShiftProjectedMinutes,
    goalMinutes,
  });

  return {
    month,
    regime: {
      id: targetRegime.id,
      effectiveFrom: targetRegime.effectiveFrom,
      monthlyHours: targetRegime.monthlyHours,
      hourlyRatePln: targetRegime.hourlyRatePln,
      ...(targetRegime.label ? { label: targetRegime.label } : {}),
    },
    summary: {
      goalMinutes,
      recordedMinutes,
      activeShiftProjectedMinutes,
      plannedMinutes,
      totalMinutes,
      recordedUniqueDays,
      plannedNewDays,
      maxZalacznikDays: MAX_ZALACZNIK_DAYS,
      isFeasible: optResult.isFeasible,
      infeasibleReason: optResult.infeasibleReason,
      parityAdjustedDate: optResult.parityAdjustedDate,
      goalHitProbability: sim.goalHitProbability,
      projectedFinishDate: sim.projectedFinishDate,
      unconstrainedP50Hours: sim.unconstrainedP50Hours,
    },
    todayContext: {
      date: todayWarsaw,
      hasCompletedShift: hasCompletedShiftToday,
      hasActiveShift,
      plannerStartsFrom,
    },
    days,
    habitProfile: habitModel.habitProfile,
  };
}

export async function computeMonthForecast(params: {
  db: D1Database;
  bucket?: R2Bucket;
  userId: string;
  req: ForecastMonthRequest;
  now?: Date;
}): Promise<ForecastMonthResponse> {
  const { db, bucket, userId, req } = params;
  const now = params.now ?? new Date();

  const historyStartIso = new Date(
    now.getTime() - (HISTORY_WINDOW_DAYS + 5) * 86_400_000
  ).toISOString();
  const queryEndIso = new Date(now.getTime() + 2 * 86_400_000).toISOString();

  const [events, workState, profile] = await Promise.all([
    fetchEventsForRange(db, userId, historyStartIso, queryEndIso, true),
    db
      .prepare(
        'SELECT user_id, state, active_since_utc, target_clock_out_utc, version, updated_at_utc FROM work_state WHERE user_id = ?'
      )
      .bind(userId)
      .first<WorkStateRow>(),
    getContractProfile(bucket),
  ]);

  return computeForecastFromData({
    events,
    workState: workState ?? null,
    profile: profile ?? getDefaultProfile(),
    req,
    now,
  });
}

export function buildWidgetEtag(params: {
  workStateVersion: number;
  planUpdatedAtUtc: string | null;
  warsawDate: string;
}): string {
  const planPart = params.planUpdatedAtUtc ?? 'none';
  return `W/"widget-${params.workStateVersion}-${planPart}-${params.warsawDate}"`;
}

export async function getWidgetForecast(params: {
  db: D1Database;
  bucket?: R2Bucket;
  userId: string;
  now?: Date;
}): Promise<{ payload: ForecastWidgetResponse; etag: string }> {
  const { db, bucket, userId } = params;
  const now = params.now ?? new Date();
  const { dateString: todayWarsaw, monthString: currentMonth } = getWarsawDateComponents(now);

  const historyStartIso = new Date(
    now.getTime() - (HISTORY_WINDOW_DAYS + 5) * 86_400_000
  ).toISOString();
  const queryEndIso = new Date(now.getTime() + 2 * 86_400_000).toISOString();

  const [events, workState, profile, savedPlan] = await Promise.all([
    fetchEventsForRange(db, userId, historyStartIso, queryEndIso, true),
    db
      .prepare(
        'SELECT user_id, state, active_since_utc, target_clock_out_utc, version, updated_at_utc FROM work_state WHERE user_id = ?'
      )
      .bind(userId)
      .first<WorkStateRow>(),
    getContractProfile(bucket),
    getMonthlyPlan(db, userId, currentMonth),
  ]);

  const effectiveReq: ForecastMonthRequest = savedPlan
    ? {
        month: currentMonth,
        strategy: savedPlan.strategy,
        roundingMinutes: savedPlan.roundingMinutes,
        excludedDates: savedPlan.excludedDates,
        pinnedShifts: savedPlan.pinnedShifts,
      }
    : {
        month: currentMonth,
        strategy: 'habit',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      };

  const forecast = computeForecastFromData({
    events,
    workState: workState ?? null,
    profile: profile ?? getDefaultProfile(),
    req: effectiveReq,
    now,
  });

  // Compute planDriftMinutes vs baselinePlan (actual recorded minus baseline expected before plannerStartsFrom)
  let planDriftMinutes = 0;
  if (savedPlan && savedPlan.baselinePlan.length > 0) {
    const baselineUpToNow = savedPlan.baselinePlan
      .filter((item) => item.date < forecast.todayContext.plannerStartsFrom)
      .reduce((acc, item) => acc + item.durationMinutes, 0);
    // Compare only against delta on dates covered by baselinePlan when baseline represents remaining plan
    const firstBaselineDate = savedPlan.baselinePlan
      .map((b) => b.date)
      .sort((a, b) => a.localeCompare(b))[0];
    if (firstBaselineDate && baselineUpToNow > 0) {
      const validShifts = extractValidShifts(events).filter(
        (s) =>
          s.date.slice(0, 7) === currentMonth &&
          s.date >= firstBaselineDate &&
          s.date < forecast.todayContext.plannerStartsFrom
      );
      const actualSinceBaseline = validShifts.reduce((acc, s) => acc + s.durationMinutes, 0);
      planDriftMinutes = actualSinceBaseline - baselineUpToNow;
    }
  }

  const nextDay = forecast.days.find((d) => d.state !== 'excluded' && d.minutes > 0) ?? null;
  const nextShift = nextDay
    ? {
        date: nextDay.date,
        label: formatShortDayLabel(nextDay.date),
        minutes: nextDay.minutes,
        location: nextDay.suggestedLocation,
        state: (nextDay.state === 'pinned' ? 'pinned' : 'auto') as 'auto' | 'pinned',
      }
    : null;

  // Build 6-day upcoming strip starting at todayWarsaw
  const validByDate = new Map<string, { minutes: number; location: WorkLocation }>();
  for (const s of extractValidShifts(events)) {
    const prev = validByDate.get(s.date);
    validByDate.set(s.date, {
      minutes: (prev?.minutes ?? 0) + s.durationMinutes,
      location: prev?.location === 'in-office' ? 'in-office' : s.location,
    });
  }
  const dayByDate = new Map<string, ForecastDayResponse>();
  for (const d of forecast.days) {
    dayByDate.set(d.date, d);
  }

  const upcomingWeek: WidgetUpcomingDay[] = [];
  let activeLocation: WorkLocation | null = null;
  if (workState?.state === 'clocked_in') {
    const latestClockIn = await db
      .prepare(
        "SELECT location FROM events WHERE user_id = ? AND event_type = 'clock_in' ORDER BY occurred_at_utc DESC, created_at_utc DESC, rowid DESC LIMIT 1"
      )
      .bind(userId)
      .first<{ location?: WorkLocation | null }>();
    activeLocation = latestClockIn?.location ?? 'remote';
  }

  for (let i = 0; i < 6; i++) {
    const date = addDaysYmd(todayWarsaw, i);
    const wd = weekdayMon0(date);
    const dow = DOW_SHORT[wd];
    const holidayName = getPolishHolidays(parseInt(date.slice(0, 4), 10)).get(date);
    const completed = validByDate.get(date);
    const planned = dayByDate.get(date);

    if (i === 0 && forecast.todayContext.hasActiveShift) {
      upcomingWeek.push({
        date,
        dow,
        minutes: forecast.summary.activeShiftProjectedMinutes,
        location: activeLocation ?? planned?.suggestedLocation ?? 'remote',
        status: 'active',
      });
    } else if (completed) {
      upcomingWeek.push({
        date,
        dow,
        minutes: completed.minutes,
        location: completed.location,
        status: 'completed',
      });
    } else if (planned && planned.state !== 'excluded' && planned.minutes > 0) {
      upcomingWeek.push({
        date,
        dow,
        minutes: planned.minutes,
        location: planned.suggestedLocation,
        status: 'planned',
      });
    } else if (holidayName) {
      upcomingWeek.push({
        date,
        dow,
        minutes: 0,
        location: null,
        status: 'holiday',
      });
    } else {
      upcomingWeek.push({
        date,
        dow,
        minutes: 0,
        location: null,
        status: 'off',
      });
    }
  }

  const etag = buildWidgetEtag({
    workStateVersion: workState?.version ?? 0,
    planUpdatedAtUtc: savedPlan?.updatedAtUtc ?? null,
    warsawDate: todayWarsaw,
  });

  return {
    etag,
    payload: {
      month: currentMonth,
      state: workState?.state === 'clocked_in' ? 'clocked_in' : 'clocked_out',
      recordedMinutes: forecast.summary.recordedMinutes,
      goalMinutes: forecast.summary.goalMinutes,
      recordedUniqueDays: forecast.summary.recordedUniqueDays,
      maxZalacznikDays: MAX_ZALACZNIK_DAYS,
      goalHitProbability: forecast.summary.goalHitProbability,
      projectedFinishDate: forecast.summary.projectedFinishDate,
      planDriftMinutes,
      nextShift,
      upcomingWeek,
      generatedAtUtc: now.toISOString(),
    },
  };
}
