import type { D1Database } from '@cloudflare/workers-types';
import type {
  EventRow,
  EventType,
  LatestEventInfo,
  StatusResponse,
  WorkLocation,
  WorkState,
} from './types';

const WARSAW_TZ = 'Europe/Warsaw';

/**
 * Truncates a Date or ISO timestamp string to minute precision (zeroes out seconds and milliseconds).
 */
export function truncateToMinute(date: Date | string): Date {
  const ms = typeof date === 'string' ? new Date(date).getTime() : date.getTime();
  return new Date(Math.floor(ms / 60_000) * 60_000);
}

export function getWarsawDateComponents(date: Date): {
  dateString: string;
  monthString: string;
} {
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone: WARSAW_TZ,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  });
  const dateString = formatter.format(date); // Format: YYYY-MM-DD
  const monthString = dateString.slice(0, 7); // Format: YYYY-MM
  return { dateString, monthString };
}

export function formatDuration(totalSeconds: number): string {
  if (totalSeconds <= 0) return '0h 0m';
  const hours = Math.floor(totalSeconds / 3600);
  const minutes = Math.floor((totalSeconds % 3600) / 60);
  return `${hours}h ${minutes}m`;
}

/**
 * Converts a wall-clock date and time in Europe/Warsaw into its corresponding UTC Date instant.
 * Handles daylight saving transitions (CET UTC+1 / CEST UTC+2).
 */
export function warsawWallClockToUtc(
  year: number,
  month: number, // 1-12
  day: number,
  hour = 0,
  minute = 0,
  second = 0
): Date {
  const targetAsUtcMs = Date.UTC(year, month - 1, day, hour, minute, second);

  const getOffsetMsAt = (instant: Date): number => {
    const parts = new Intl.DateTimeFormat('en-CA', {
      timeZone: WARSAW_TZ,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      hour12: false,
    }).formatToParts(instant);

    const getPart = (type: string) =>
      parseInt(parts.find((p) => p.type === type)?.value || '0', 10);
    const warsawYear = getPart('year');
    const warsawMonth = getPart('month');
    const warsawDay = getPart('day');
    let warsawHour = getPart('hour');
    if (warsawHour === 24) warsawHour = 0;
    const warsawMinute = getPart('minute');
    const warsawSecond = getPart('second');

    const warsawAsUtc = Date.UTC(
      warsawYear,
      warsawMonth - 1,
      warsawDay,
      warsawHour,
      warsawMinute,
      warsawSecond
    );
    return warsawAsUtc - instant.getTime();
  };

  // Two-pass offset resolution ensures exact conversion across DST transition hours.
  const firstGuess = new Date(targetAsUtcMs - getOffsetMsAt(new Date(targetAsUtcMs)));
  const refinedOffsetMs = getOffsetMsAt(firstGuess);
  return new Date(targetAsUtcMs - refinedOffsetMs);
}

/**
 * Returns the exact UTC start and end bounds for the previous calendar month in Europe/Warsaw.
 * Uses half-open interval [startIso, endIso).
 */
export function getPreviousWarsawMonthRangeUtc(now: Date = new Date()): {
  startIso: string;
  endIso: string;
  monthString: string;
} {
  const { monthString: currentMonthString } = getWarsawDateComponents(now);
  const currentYear = parseInt(currentMonthString.slice(0, 4), 10);
  const currentMonth = parseInt(currentMonthString.slice(5, 7), 10);

  let prevYear = currentYear;
  let prevMonth = currentMonth - 1;
  if (prevMonth === 0) {
    prevMonth = 12;
    prevYear -= 1;
  }

  const monthString = `${prevYear}-${String(prevMonth).padStart(2, '0')}`;
  const startUtc = warsawWallClockToUtc(prevYear, prevMonth, 1, 0, 0, 0);
  const endUtc = warsawWallClockToUtc(currentYear, currentMonth, 1, 0, 0, 0);

  return {
    startIso: startUtc.toISOString(),
    endIso: endUtc.toISOString(),
    monthString,
  };
}

/**
 * Returns the exact UTC start and end bounds for any specified calendar year and month in Europe/Warsaw.
 */
export function getWarsawMonthRangeUtc(
  year: number,
  month: number
): {
  startIso: string;
  endIso: string;
  monthString: string;
  year: number;
  month: number;
  daysInMonth: number;
} {
  let nextYear = year;
  let nextMonth = month + 1;
  if (nextMonth === 13) {
    nextMonth = 1;
    nextYear += 1;
  }

  const startUtc = warsawWallClockToUtc(year, month, 1, 0, 0, 0);
  const endUtc = warsawWallClockToUtc(nextYear, nextMonth, 1, 0, 0, 0);
  const daysInMonth = new Date(Date.UTC(year, month, 0)).getUTCDate();
  const monthString = `${year}-${String(month).padStart(2, '0')}`;

  return {
    startIso: startUtc.toISOString(),
    endIso: endUtc.toISOString(),
    monthString,
    year,
    month,
    daysInMonth,
  };
}

/**
 * Returns the exact UTC start and end bounds for the current calendar month in Europe/Warsaw.
 * Uses half-open interval [startIso, endIso) so the 1st 00:00 and last day 23:59 Warsaw time are exact.
 */
export function getCurrentWarsawMonthRangeUtc(now: Date = new Date()): {
  startIso: string;
  endIso: string;
  monthString: string;
  year: number;
  month: number;
  daysInMonth: number;
} {
  const { monthString } = getWarsawDateComponents(now);
  const year = parseInt(monthString.slice(0, 4), 10);
  const month = parseInt(monthString.slice(5, 7), 10);
  return getWarsawMonthRangeUtc(year, month);
}

/**
 * Converts YYYY-MM-DD start and end dates in Europe/Warsaw into a half-open UTC interval [startIso, endIso).
 */
export function warsawDateRangeToUtc(
  startDateYmd: string,
  endDateYmd: string
): { startIso: string; endIso: string } {
  const [sYear, sMonth, sDay] = startDateYmd.slice(0, 10).split('-').map((n) => parseInt(n, 10));
  const [eYear, eMonth, eDay] = endDateYmd.slice(0, 10).split('-').map((n) => parseInt(n, 10));

  const startUtc = warsawWallClockToUtc(sYear, sMonth, sDay, 0, 0, 0);
  const nextDayUtcDate = new Date(Date.UTC(eYear, eMonth - 1, eDay + 1));
  const endUtc = warsawWallClockToUtc(
    nextDayUtcDate.getUTCFullYear(),
    nextDayUtcDate.getUTCMonth() + 1,
    nextDayUtcDate.getUTCDate(),
    0,
    0,
    0
  );

  return {
    startIso: startUtc.toISOString(),
    endIso: endUtc.toISOString(),
  };
}

export function pairShifts(events: EventRow[]): {
  clockIn: EventRow;
  clockOut: EventRow;
  durationSeconds: number;
}[] {
  const shifts: {
    clockIn: EventRow;
    clockOut: EventRow;
    durationSeconds: number;
  }[] = [];

  let pendingClockIn: EventRow | null = null;

  for (const event of events) {
    if (event.event_type === 'clock_in') {
      pendingClockIn = event;
    } else if (event.event_type === 'clock_out' && pendingClockIn) {
      const inTime = truncateToMinute(pendingClockIn.occurred_at_utc).getTime();
      const outTime = truncateToMinute(event.occurred_at_utc).getTime();
      const durationSeconds = Math.max(0, Math.floor((outTime - inTime) / 1000));
      shifts.push({
        clockIn: pendingClockIn,
        clockOut: event,
        durationSeconds,
      });
      pendingClockIn = null;
    }
  }

  return shifts;
}

export async function calculateDurations(
  db: D1Database,
  userId: string,
  currentState: WorkState,
  activeSinceUtc: string | null,
  now: Date,
  excludeEventId?: string
): Promise<{ todaySeconds: number; monthSeconds: number }> {
  const { dateString: todayString, monthString: currentMonthString } =
    getWarsawDateComponents(now);

  // Fetch events for the current month window
  // Query starts 48 hours prior to UTC 1st to include shifts starting 00:00-02:00 Warsaw time (UTC+1/UTC+2)
  const firstOfMonthUtc = new Date(Date.parse(`${currentMonthString}-01T00:00:00.000Z`));
  const queryStartUtc = new Date(firstOfMonthUtc.getTime() - 48 * 60 * 60 * 1000).toISOString();

  const { results: rawEvents } = await db
    .prepare(
      `SELECT * FROM events 
       WHERE user_id = ? AND occurred_at_utc >= ? 
       ORDER BY occurred_at_utc ASC, created_at_utc ASC, rowid ASC`
    )
    .bind(userId, queryStartUtc)
    .all<EventRow>();

  const allEvents = rawEvents ?? [];
  const events = excludeEventId
    ? allEvents.filter((e) => e.id !== excludeEventId)
    : allEvents;
  const shifts = pairShifts(events);

  let todaySeconds = 0;
  let monthSeconds = 0;

  for (const shift of shifts) {
    const shiftStartDate = truncateToMinute(shift.clockIn.occurred_at_utc);
    const { dateString, monthString } = getWarsawDateComponents(shiftStartDate);

    if (monthString === currentMonthString) {
      monthSeconds += shift.durationSeconds;
    }
    if (dateString === todayString) {
      todaySeconds += shift.durationSeconds;
    }
  }

  // If currently clocked in, include the ongoing active shift duration at minute precision
  if (currentState === 'clocked_in' && activeSinceUtc) {
    const activeStartDate = truncateToMinute(activeSinceUtc);
    const nowMinute = truncateToMinute(now);
    const activeDuration = Math.max(
      0,
      Math.floor((nowMinute.getTime() - activeStartDate.getTime()) / 1000)
    );
    const { dateString, monthString } = getWarsawDateComponents(activeStartDate);

    if (monthString === currentMonthString) {
      monthSeconds += activeDuration;
    }
    if (dateString === todayString) {
      todaySeconds += activeDuration;
    }
  }

  return { todaySeconds, monthSeconds };
}

export interface StatusSnapshot {
  status: StatusResponse;
  version: number;
}

export async function getStatusSnapshot(
  db: D1Database,
  userId: string,
  now: Date = new Date()
): Promise<StatusSnapshot> {
  const stateRow = await db
    .prepare(
      'SELECT user_id, state, active_since_utc, target_clock_out_utc, version, updated_at_utc FROM work_state WHERE user_id = ?'
    )
    .bind(userId)
    .first<{
      user_id: string;
      state: WorkState;
      active_since_utc: string | null;
      target_clock_out_utc: string | null;
      version: number;
      updated_at_utc: string;
    }>();

  const currentState: WorkState = stateRow?.state ?? 'clocked_out';
  const activeSince = stateRow?.active_since_utc ?? null;
  const targetClockOutUtc =
    currentState === 'clocked_in' ? (stateRow?.target_clock_out_utc ?? null) : null;
  const version = stateRow?.version ?? 0;

  const { todaySeconds, monthSeconds } = await calculateDurations(
    db,
    userId,
    currentState,
    activeSince,
    now
  );

  const latestEventRow = await db
    .prepare(
      'SELECT id, event_type, occurred_at_utc, created_at_utc, location FROM events WHERE user_id = ? ORDER BY occurred_at_utc DESC, created_at_utc DESC, rowid DESC LIMIT 1'
    )
    .bind(userId)
    .first<{
      id: string;
      event_type: EventType;
      occurred_at_utc: string;
      created_at_utc: string;
      location?: WorkLocation | null;
    }>();

  const latestEvent: LatestEventInfo | null = latestEventRow
    ? {
        id: latestEventRow.id,
        eventType: latestEventRow.event_type,
        occurredAtUtc: latestEventRow.occurred_at_utc,
        createdAtUtc: latestEventRow.created_at_utc,
        location: latestEventRow.location ?? 'remote',
      }
    : null;

  let activeLocation: WorkLocation | null = null;
  if (currentState === 'clocked_in') {
    if (latestEventRow?.event_type === 'clock_in') {
      activeLocation = latestEventRow.location ?? 'remote';
    } else {
      const latestClockInRow = await db
        .prepare(
          "SELECT location FROM events WHERE user_id = ? AND event_type = 'clock_in' ORDER BY occurred_at_utc DESC, created_at_utc DESC, rowid DESC LIMIT 1"
        )
        .bind(userId)
        .first<{ location?: WorkLocation | null }>();
      activeLocation = latestClockInRow?.location ?? 'remote';
    }
  }

  return {
    version,
    status: {
      state: currentState,
      activeLocation,
      activeSince,
      targetClockOutUtc,
      serverTime: now.toISOString(),
      todaySeconds,
      monthSeconds,
      latestEvent,
    },
  };
}

export async function getStatus(
  db: D1Database,
  userId: string,
  now: Date = new Date()
): Promise<StatusResponse> {
  const { status } = await getStatusSnapshot(db, userId, now);
  return status;
}
