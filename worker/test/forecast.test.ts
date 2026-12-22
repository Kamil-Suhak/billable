import { describe, it, expect } from 'vitest';
import worker from '../src/index';
import type { Env, EventRow, WorkLocation, WorkStateRow } from '../src/types';
import { MockD1Database } from './mock-d1';
import { hashDeviceToken } from '../src/auth';
import { warsawWallClockToUtc } from '../src/status';
import { getPolishHolidays } from '../src/forecast/holidays';
import { buildHabitModel, extractValidShifts, aggregateDailyRecords } from '../src/forecast/habits';
import { optimizeSchedule } from '../src/forecast/optimizer';
import { computeForecastFromData } from '../src/forecast';
import {
  resolveRegimeForDate,
  materializeProfileForDate,
  type ContractProfile,
} from '../src/reports/contract_types';
import {
  computeReportStats,
  createZipBuffer,
  pairEventsIntoReportShifts,
} from '../src/reports/excel_generator';
import { aggregateDailyContractHours } from '../src/reports/docx_generator';
import {
  handleClockIn,
  handleSwitchLocation,
  validateSwitchLocationRequest,
  DEFAULT_USER_ID,
} from '../src/clock';

const PEPPER = 'test-pepper-forecast';
const RAW_TOKEN = 'test-device-token-forecast';

const REAL_OCT_DEC_2026_SHIFTS: Array<{
  date: string;
  start: string;
  end: string;
  loc: WorkLocation;
  src: EventRow['source'];
}> = [
  { date: '2026-10-01', start: '09:30', end: '17:30', loc: 'remote', src: 'admin_manual' },
  { date: '2026-10-05', start: '10:11', end: '14:11', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-07', start: '08:59', end: '17:59', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-08', start: '09:31', end: '16:31', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-12', start: '05:34', end: '05:34', loc: 'remote', src: 'flutter_app' }, // ghost tap 0m
  { date: '2026-10-12', start: '10:01', end: '12:01', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-14', start: '10:00', end: '17:10', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-15', start: '10:02', end: '18:02', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-18', start: '16:55', end: '19:45', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-19', start: '10:42', end: '12:15', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-20', start: '17:00', end: '21:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-21', start: '09:40', end: '17:40', loc: 'remote', src: 'admin_manual' },
  { date: '2026-10-23', start: '14:00', end: '14:47', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-25', start: '15:15', end: '20:15', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-26', start: '10:00', end: '14:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-10-28', start: '09:30', end: '18:10', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-11-03', start: '10:00', end: '11:30', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-04', start: '10:00', end: '17:30', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-11-05', start: '16:00', end: '21:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-08', start: '18:00', end: '23:30', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-09', start: '10:00', end: '12:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-12', start: '09:00', end: '17:00', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-11-13', start: '14:30', end: '20:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-15', start: '14:00', end: '19:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-16', start: '10:00', end: '11:30', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-18', start: '09:10', end: '17:10', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-11-19', start: '10:30', end: '16:30', loc: 'remote', src: 'admin_manual' },
  { date: '2026-11-22', start: '17:00', end: '21:30', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-23', start: '10:20', end: '11:20', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-24', start: '12:30', end: '16:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-11-25', start: '13:35', end: '17:35', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-11-26', start: '09:30', end: '17:30', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-11-30', start: '10:00', end: '13:30', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-02', start: '13:00', end: '17:30', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-12-04', start: '13:00', end: '20:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-07', start: '10:30', end: '16:30', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-09', start: '14:00', end: '22:00', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-12-10', start: '12:00', end: '19:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-11', start: '09:30', end: '17:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-14', start: '10:00', end: '14:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-16', start: '09:00', end: '16:00', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-12-17', start: '10:30', end: '18:30', loc: 'in-office', src: 'flutter_app' },
  { date: '2026-12-19', start: '13:00', end: '21:00', loc: 'remote', src: 'flutter_app' },
  { date: '2026-12-21', start: '17:00', end: '23:00', loc: 'remote', src: 'flutter_app' },
];

function buildEventsFromShifts(
  shifts: Array<{ date: string; start: string; end: string; loc: WorkLocation; src: EventRow['source'] }>
): EventRow[] {
  const events: EventRow[] = [];
  let seq = 1;
  for (const s of shifts) {
    const [y, m, d] = s.date.split('-').map((n) => parseInt(n, 10));
    const [sh, sm] = s.start.split(':').map((n) => parseInt(n, 10));
    const [eh, em] = s.end.split(':').map((n) => parseInt(n, 10));
    const inIso = warsawWallClockToUtc(y, m, d, sh, sm, 0).toISOString();
    const outIso = warsawWallClockToUtc(y, m, d, eh, em, 0).toISOString();
    const inId = `evt-${seq++}`;
    events.push({
      id: inId,
      request_id: `req-${inId}`,
      user_id: DEFAULT_USER_ID,
      device_id: 'dev-1',
      event_type: 'clock_in',
      source: s.src,
      occurred_at_utc: inIso,
      created_at_utc: inIso,
      reason: null,
      location: s.loc,
    });
    const outId = `evt-${seq++}`;
    events.push({
      id: outId,
      request_id: `req-${outId}`,
      user_id: DEFAULT_USER_ID,
      device_id: 'dev-1',
      event_type: 'clock_out',
      source: s.src,
      occurred_at_utc: outIso,
      created_at_utc: outIso,
      reason: null,
      location: s.loc,
    });
  }
  return events;
}

function createMockR2Bucket() {
  const store = new Map<string, { data: Uint8Array; uploaded: Date }>();
  return {
    store,
    async get(key: string) {
      const entry = store.get(key);
      if (!entry) return null;
      return {
        key,
        size: entry.data.byteLength,
        uploaded: entry.uploaded,
        body: entry.data,
        async text() {
          return new TextDecoder().decode(entry.data);
        },
        async arrayBuffer() {
          return entry.data.buffer.slice(
            entry.data.byteOffset,
            entry.data.byteOffset + entry.data.byteLength
          );
        },
      };
    },
    async head(key: string) {
      const entry = store.get(key);
      if (!entry) return null;
      return {
        key,
        size: entry.data.byteLength,
        uploaded: entry.uploaded,
      };
    },
    async put(key: string, value: string | Uint8Array | ArrayBuffer) {
      let bytes: Uint8Array;
      if (typeof value === 'string') {
        bytes = new TextEncoder().encode(value);
      } else if (value instanceof Uint8Array) {
        bytes = new Uint8Array(value);
      } else {
        bytes = new Uint8Array(value);
      }
      store.set(key, { data: bytes, uploaded: new Date() });
    },
    async list() {
      return { objects: [], truncated: false };
    },
  };
}

const VERSIONED_PROFILE: ContractProfile = {
  contractorName: 'Test Contractor',
  contractDate: '01.10.2026',
  hourlyRatePln: 50,
  monthlyHours: 80,
  grossAmountPln: 4000,
  issuePlace: 'Mielec',
  regimes: [
    {
      id: 'regime-2026-10',
      effectiveFrom: '2026-10-01',
      monthlyHours: 80,
      hourlyRatePln: 50,
      grossAmountPln: 4000,
      label: 'Part-time 80h',
    },
    {
      id: 'regime-2027-01',
      effectiveFrom: '2027-01-01',
      monthlyHours: 120,
      hourlyRatePln: 50,
      label: 'Expanded 120h',
    },
  ],
};

describe('Forecasting Engine & Regimes (Part 1)', () => {
  it('1. computes all 14 statutory Polish holidays offline including Wigilia and movable feasts', () => {
    const h2027 = getPolishHolidays(2027);
    expect(h2027.size).toBe(14);
    expect(h2027.get('2027-01-01')).toBe('Nowy Rok');
    expect(h2027.get('2027-01-06')).toBe('Święto Trzech Króli');
    expect(h2027.get('2027-03-28')).toBe('Wielkanoc');
    expect(h2027.get('2027-03-29')).toBe('Poniedziałek Wielkanocny');
    expect(h2027.get('2027-05-27')).toBe('Boże Ciało');
    expect(h2027.get('2027-12-24')).toBe('Wigilia Bożego Narodzenia');
    expect(h2027.get('2027-12-25')).toBe('Boże Narodzenie (1. dzień)');
    expect(h2027.get('2027-12-26')).toBe('Boże Narodzenie (2. dzień)');
  });

  it('2. drops < 5m ghost shift and honors earliestOfficeDate location anchor on real Oct–Dec 2026 data', () => {
    const events = buildEventsFromShifts(REAL_OCT_DEC_2026_SHIFTS);
    const model = buildHabitModel({
      events,
      profile: VERSIONED_PROFILE,
      targetMonth: '2026-12',
      referenceDateYmd: '2026-12-21',
    });

    // 44 raw rows minus 1 ghost tap (2026-10-12 05:34-05:34) = 43 valid shifts
    expect(model.shifts).toHaveLength(43);
    expect(model.earliestOfficeDate).toBe('2026-10-28');
    // Wednesday (index 2): every post-Oct-28 Wednesday was in-office -> officeProb > 0.80
    expect(model.habitProfile[2].officeProb).toBeGreaterThan(0.8);
    // Monday (index 0): never in-office -> low officeProb
    expect(model.habitProfile[0].officeProb).toBeLessThan(0.25);
  });

  it('3. handles 80h -> 120h regime transition cleanly on real Oct–Dec 2026 data', () => {
    const splitShifts = REAL_OCT_DEC_2026_SHIFTS.flatMap((s) =>
      s.date === '2026-12-09'
        ? [
            { date: '2026-12-09', start: '14:00', end: '18:00', loc: 'in-office' as WorkLocation, src: s.src },
            { date: '2026-12-09', start: '18:00', end: '22:00', loc: 'remote' as WorkLocation, src: s.src },
          ]
        : [s]
    );
    const events = buildEventsFromShifts(splitShifts);

    const dec09 = aggregateDailyRecords(extractValidShifts(events)).find(
      (d) => d.date === '2026-12-09'
    );
    expect(dec09).toBeDefined();
    expect(dec09!.minutes).toBe(480);
    expect(dec09!.location).toBe('in-office');
    expect(dec09!.officeHours).toBe(4);
    expect(dec09!.remoteHours).toBe(4);
    expect(dec09!.shiftCount).toBe(2);

    const janForecast = computeForecastFromData({
      events,
      workState: null,
      profile: VERSIONED_PROFILE,
      req: {
        month: '2027-01',
        strategy: 'habit',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      },
      now: new Date('2027-01-01T08:00:00.000Z'),
    });

    expect(janForecast.regime.monthlyHours).toBe(120);
    expect(janForecast.summary.isFeasible).toBe(true);
    expect(janForecast.summary.goalMinutes).toBe(7200);
    expect(janForecast.summary.plannedMinutes).toBe(7200);
    expect(janForecast.summary.totalMinutes).toBe(7200);
    expect(janForecast.summary.plannedNewDays).toBeGreaterThanOrEqual(16);
    expect(janForecast.summary.plannedNewDays).toBeLessThanOrEqual(21);

    const jan1 = janForecast.days.find((d) => d.date === '2027-01-01');
    const jan6 = janForecast.days.find((d) => d.date === '2027-01-06');
    expect(jan1?.isHoliday).toBe(true);
    expect(jan1?.minutes).toBe(0);
    expect(jan6?.isHoliday).toBe(true);
    expect(jan6?.minutes).toBe(0);

    // Compact must use <= days than habit and still sum exactly to 7200
    const compact = computeForecastFromData({
      events,
      workState: null,
      profile: VERSIONED_PROFILE,
      req: {
        month: '2027-01',
        strategy: 'compact',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      },
      now: new Date('2027-01-01T08:00:00.000Z'),
    });
    expect(compact.summary.isFeasible).toBe(true);
    expect(compact.summary.totalMinutes).toBe(7200);
    expect(compact.summary.plannedNewDays).toBeLessThanOrEqual(janForecast.summary.plannedNewDays);

    // Frontload sums exactly to 7200
    const frontload = computeForecastFromData({
      events,
      workState: null,
      profile: VERSIONED_PROFILE,
      req: {
        month: '2027-01',
        strategy: 'frontload',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      },
      now: new Date('2027-01-01T08:00:00.000Z'),
    });
    expect(frontload.summary.isFeasible).toBe(true);
    expect(frontload.summary.totalMinutes).toBe(7200);
  });

  it('4. strictly enforces the 23-row Załącznik cap (20 recorded + 18h left -> <= 3 new days)', () => {
    const candidates = Array.from({ length: 8 }, (_, idx) => ({
      date: `2027-01-${String(24 + idx).padStart(2, '0')}`,
      weekday: idx % 7,
      isHoliday: false,
      workProb: 0.7,
      usualHours: 5.0,
      flexStd: 1.5,
      officeProb: 0.2,
    }));

    const res = optimizeSchedule({
      candidates,
      remainingMinutes: 18 * 60,
      maxNewDays: 23 - 20,
      strategy: 'habit',
      roundingMinutes: 60,
    });

    expect(res.isFeasible).toBe(true);
    const active = res.shifts.filter((s) => s.minutes > 0);
    expect(active.length).toBeLessThanOrEqual(3);
    expect(active.reduce((a, s) => a + s.minutes, 0)).toBe(18 * 60);
    expect(active.every((s) => s.minutes === 360)).toBe(true);
  });

  it('5. performs parity-aware rounding (73h 30m recorded -> 80h 00m goal, step=60)', () => {
    const candidates = [
      { date: '2026-12-28', weekday: 0, isHoliday: false, workProb: 0.9, usualHours: 3.0, flexStd: 0.8, officeProb: 0.1 },
      { date: '2026-12-29', weekday: 1, isHoliday: false, workProb: 0.8, usualHours: 3.5, flexStd: 2.2, officeProb: 0.1 },
    ];

    const res = optimizeSchedule({
      candidates,
      remainingMinutes: 4800 - 4410, // 390m (6h 30m)
      maxNewDays: 10,
      strategy: 'habit',
      roundingMinutes: 60,
    });

    expect(res.isFeasible).toBe(true);
    expect(res.parityAdjustedDate).toBe('2026-12-29'); // highest flexStd
    const active = res.shifts.filter((s) => s.minutes > 0);
    expect(active.reduce((a, s) => a + s.minutes, 0)).toBe(390);
    const halfHourDays = active.filter((s) => s.minutes % 60 === 30);
    expect(halfHourDays).toHaveLength(1);
    expect(halfHourDays[0].date).toBe('2026-12-29');
  });

  it('6. handles real Dec 2026 state as of 2026-12-22 (68h 0m recorded, excludes Dec 24-26)', () => {
    const events = buildEventsFromShifts(REAL_OCT_DEC_2026_SHIFTS);
    const decForecast = computeForecastFromData({
      events,
      workState: null,
      profile: VERSIONED_PROFILE,
      req: {
        month: '2026-12',
        strategy: 'habit',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      },
      now: new Date('2026-12-22T12:00:00.000Z'),
    });

    // Verify December recorded hours from the real XLSX: 4.5+7+6+8+7+7.5+4+7+8+8+6 = 73.0h (4380m)
    expect(decForecast.summary.recordedMinutes).toBe(73 * 60);
    expect(decForecast.summary.goalMinutes).toBe(80 * 60);
    expect(decForecast.summary.isFeasible).toBe(true);
    expect(decForecast.summary.plannedMinutes).toBe(7 * 60);
    expect(decForecast.summary.totalMinutes).toBe(80 * 60);
    expect(decForecast.days.find((d) => d.date === '2026-12-24')?.minutes).toBe(0);
    expect(decForecast.days.find((d) => d.date === '2026-12-25')?.minutes).toBe(0);
    expect(decForecast.days.find((d) => d.date === '2026-12-26')?.minutes).toBe(0);
    expect(decForecast.todayContext.hasCompletedShift).toBe(false);
    expect(decForecast.todayContext.plannerStartsFrom).toBe('2026-12-22');
  });

  it('7. makes todayContext shift-aware for active and completed shifts today', () => {
    const events = buildEventsFromShifts([
      { date: '2027-01-10', start: '09:00', end: '17:00', loc: 'remote', src: 'flutter_app' },
    ]);
    // Completed shift today (2027-01-10)
    const afterDone = computeForecastFromData({
      events,
      workState: null,
      profile: VERSIONED_PROFILE,
      req: {
        month: '2027-01',
        strategy: 'habit',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      },
      now: new Date('2027-01-10T18:00:00.000Z'),
    });
    expect(afterDone.todayContext.hasCompletedShift).toBe(true);
    expect(afterDone.todayContext.plannerStartsFrom).toBe('2027-01-11');

    // Active shift today (2027-01-11 09:00 with 8h target)
    const activeStartUtc = warsawWallClockToUtc(2027, 1, 11, 9, 0, 0).toISOString();
    const targetEndUtc = warsawWallClockToUtc(2027, 1, 11, 17, 0, 0).toISOString();
    const ws: WorkStateRow = {
      user_id: DEFAULT_USER_ID,
      state: 'clocked_in',
      active_since_utc: activeStartUtc,
      target_clock_out_utc: targetEndUtc,
      version: 2,
      updated_at_utc: activeStartUtc,
    };
    const duringActive = computeForecastFromData({
      events,
      workState: ws,
      profile: VERSIONED_PROFILE,
      req: {
        month: '2027-01',
        strategy: 'habit',
        roundingMinutes: 60,
        excludedDates: [],
        pinnedShifts: {},
      },
      now: warsawWallClockToUtc(2027, 1, 11, 11, 0, 0),
    });
    expect(duringActive.todayContext.hasActiveShift).toBe(true);
    expect(duringActive.todayContext.plannerStartsFrom).toBe('2027-01-12');
    expect(duringActive.summary.activeShiftProjectedMinutes).toBe(480);
    expect(duringActive.summary.recordedMinutes).toBe(480);
    expect(duringActive.summary.recordedUniqueDays).toBe(2);
    expect(duringActive.summary.totalMinutes).toBe(7200);
  });

  it('8. multi-shift same-day reports: excel counts distinct days and ignores <5m ghosts in average; docx sums hours', () => {
    const events = buildEventsFromShifts([
      { date: '2026-12-09', start: '14:00', end: '18:00', loc: 'in-office', src: 'flutter_app' },
      { date: '2026-12-09', start: '18:25', end: '22:25', loc: 'remote', src: 'flutter_app' },
      { date: '2026-12-12', start: '05:34', end: '05:34', loc: 'remote', src: 'flutter_app' }, // ghost
    ]);

    const excelShifts = pairEventsIntoReportShifts(events);
    expect(excelShifts).toHaveLength(3);
    const stats = computeReportStats(excelShifts);
    expect(stats.totalDays).toBe(2); // distinct dates: Dec 09 and Dec 12
    expect(stats.totalHours).toBe(8);
    expect(stats.averageShiftMinutes).toBe(240); // ignores 0m ghost -> (240+240)/2 = 240

    const docxRows = aggregateDailyContractHours(events, [], '2026-12', 8);
    expect(docxRows).toHaveLength(1);
    expect(docxRows[0].date).toBe('2026-12-09');
    expect(docxRows[0].durationMinutes).toBe(480);
    expect(docxRows[0].durationHours).toBe(8);
  });

  it('9. atomic switch-location splits shift, carries target over commuteMinutes, rejects bad states, and replays idempotently', async () => {
    const db = new MockD1Database() as unknown as D1Database & MockD1Database;
    const startUtc = new Date('2027-01-19T13:00:00.000Z'); // 14:00 CET
    await handleClockIn(
      db,
      'dev-1',
      {
        requestId: 'req-in-1',
        source: 'flutter_app',
        location: 'in-office',
        targetMinutes: 480, // 8h -> ends 21:00Z
      },
      startUtc
    );

    const switchAt = new Date('2027-01-19T17:00:00.000Z'); // 4h worked, 4h remaining
    const req = validateSwitchLocationRequest({
      requestId: 'req-switch-1',
      source: 'flutter_app',
      newLocation: 'remote',
      commuteMinutes: 25,
    });

    const first = await handleSwitchLocation(db, 'dev-1', req, switchAt);
    expect(first.previousLocation).toBe('in-office');
    expect(first.newLocation).toBe('remote');
    expect(first.commuteMinutes).toBe(25);
    expect(first.clockOutAtUtc).toBe('2027-01-19T17:00:00.000Z');
    expect(first.newClockInAtUtc).toBe('2027-01-19T17:25:00.000Z');
    // 4h remaining preserved from 17:25Z -> 21:25Z
    expect(first.targetClockOutUtc).toBe('2027-01-19T21:25:00.000Z');

    // Paired clock_out + clock_in events exist with reason 'Location switch'
    const switchEvents = db.events.filter((e) => e.reason === 'Location switch');
    expect(switchEvents).toHaveLength(2);
    expect(switchEvents[0].event_type).toBe('clock_out');
    expect(switchEvents[0].location).toBe('in-office');
    expect(switchEvents[1].event_type).toBe('clock_in');
    expect(switchEvents[1].location).toBe('remote');

    // Idempotent replay returns cached identical JSON
    const replay = await handleSwitchLocation(db, 'dev-1', req, new Date('2027-01-19T17:05:00.000Z'));
    expect(replay).toEqual(first);
    expect(db.events.filter((e) => e.reason === 'Location switch')).toHaveLength(2);

    // Rejects switching to same active location ('remote' -> 'remote') with 409
    await expect(
      handleSwitchLocation(
        db,
        'dev-1',
        { requestId: 'req-switch-same', source: 'flutter_app', newLocation: 'remote', commuteMinutes: 0 },
        new Date('2027-01-19T17:30:00.000Z')
      )
    ).rejects.toMatchObject({ status: 409 });

    // Rejects invalid commuteMinutes
    expect(() =>
      validateSwitchLocationRequest({
        requestId: 'bad-commute',
        source: 'flutter_app',
        newLocation: 'in-office',
        commuteMinutes: 240,
      })
    ).toThrow();
  });

  it('10. resolves versioned regimes without bleeding stale parent grossAmountPln', () => {
    expect(resolveRegimeForDate(VERSIONED_PROFILE, '2026-12').monthlyHours).toBe(80);
    expect(resolveRegimeForDate(VERSIONED_PROFILE, '2027-01').monthlyHours).toBe(120);

    const janMat = materializeProfileForDate(VERSIONED_PROFILE, '2027-01');
    expect(janMat.monthlyHours).toBe(120);
    expect(janMat.hourlyRatePln).toBe(50);
    expect(janMat.grossAmountPln).toBe(6000); // NOT stale 4000!
  });

  it('11. serves HTTP API routes: plan PUT/GET, widget ETag/304, contract-profile PUT, PNG/DOCX magic-byte validation', async () => {
    const db = new MockD1Database();
    db.devices.push({
      id: 'dev-1',
      name: 'Test Device',
      token_hash: await hashDeviceToken(RAW_TOKEN, PEPPER),
      enabled: 1,
      created_at_utc: '2026-10-01T00:00:00.000Z',
    });
    const bucket = createMockR2Bucket();
    const env: Env = {
      DB: db as unknown as D1Database,
      DEVICE_TOKEN_PEPPER: PEPPER,
      REPORTS_BUCKET: bucket as unknown as R2Bucket,
    };

    const authHeaders = {
      Authorization: `Bearer ${RAW_TOKEN}`,
      'Content-Type': 'application/json',
    };

    // OPTIONS allows PUT
    const optRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/contract-profile', { method: 'OPTIONS' }),
      env
    );
    expect(optRes.headers.get('Access-Control-Allow-Methods')).toContain('PUT');

    // PUT contract-profile with versioned regimes
    const putProfRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/contract-profile', {
        method: 'PUT',
        headers: authHeaders,
        body: JSON.stringify(VERSIONED_PROFILE),
      }),
      env
    );
    expect(putProfRes.status).toBe(200);
    const profJson = (await putProfRes.json()) as {
      regimes: unknown[];
      assets: { signature: { exists: boolean }; template: { exists: boolean } };
    };
    expect(profJson.regimes).toHaveLength(2);
    expect(profJson.assets.signature.exists).toBe(false);
    expect(profJson.assets.template.exists).toBe(false);

    // Reject invalid PNG magic bytes
    const badPngRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/assets/signature', {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${RAW_TOKEN}`,
          'Content-Type': 'image/png',
        },
        body: new Uint8Array([0x00, 0x01, 0x02, 0x03]),
      }),
      env
    );
    expect(badPngRes.status).toBe(400);

    // Accept valid PNG magic bytes & stream back
    const validPng = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00]);
    const okPngRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/assets/signature', {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${RAW_TOKEN}`,
          'Content-Type': 'image/png',
        },
        body: validPng,
      }),
      env
    );
    expect(okPngRes.status).toBe(200);
    const getPngRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/assets/signature', {
        headers: { Authorization: `Bearer ${RAW_TOKEN}` },
      }),
      env
    );
    expect(getPngRes.status).toBe(200);
    expect(getPngRes.headers.get('Content-Type')).toBe('image/png');

    // Reject ZIP without word/document.xml
    const badZip = createZipBuffer([
      { path: 'other.txt', data: new TextEncoder().encode('hello') },
    ]);
    const badDocxRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/assets/template', {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${RAW_TOKEN}`,
          'Content-Type': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        },
        body: badZip,
      }),
      env
    );
    expect(badDocxRes.status).toBe(400);

    // Accept valid minimal DOCX containing word/document.xml
    const goodZip = createZipBuffer([
      { path: 'word/document.xml', data: new TextEncoder().encode('<w:document/>') },
    ]);
    const okDocxRes = await worker.fetch(
      new Request('https://example.com/api/v1/reports/assets/template', {
        method: 'PUT',
        headers: {
          Authorization: `Bearer ${RAW_TOKEN}`,
          'Content-Type': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        },
        body: goodZip,
      }),
      env
    );
    expect(okDocxRes.status).toBe(200);

    // GET contract-profile now reports both assets present
    const profAfter = (await (
      await worker.fetch(
        new Request('https://example.com/api/v1/reports/contract-profile', {
          headers: { Authorization: `Bearer ${RAW_TOKEN}` },
        }),
        env
      )
    ).json()) as {
      assets: { signature: { exists: boolean }; template: { exists: boolean } };
    };
    expect(profAfter.assets.signature.exists).toBe(true);
    expect(profAfter.assets.template.exists).toBe(true);

    // Save & load monthly plan
    const saveRes = await worker.fetch(
      new Request('https://example.com/api/v1/forecast/plan/2027-01', {
        method: 'PUT',
        headers: authHeaders,
        body: JSON.stringify({
          strategy: 'frontload',
          roundingMinutes: 60,
          excludedDates: ['2027-01-28'],
          pinnedShifts: { '2027-01-27': 480 },
          baselinePlan: [],
        }),
      }),
      env
    );
    expect(saveRes.status).toBe(200);

    const loadRes = await worker.fetch(
      new Request('https://example.com/api/v1/forecast/plan/2027-01', {
        headers: { Authorization: `Bearer ${RAW_TOKEN}` },
      }),
      env
    );
    expect(loadRes.status).toBe(200);
    const loadedPlan = (await loadRes.json()) as {
      strategy: string;
      excludedDates: string[];
      pinnedShifts: Record<string, number>;
    };
    expect(loadedPlan.strategy).toBe('frontload');
    expect(loadedPlan.excludedDates).toEqual(['2027-01-28']);
    expect(loadedPlan.pinnedShifts).toEqual({ '2027-01-27': 480 });

    // Widget GET returns ETag and honors If-None-Match -> 304
    const w1 = await worker.fetch(
      new Request('https://example.com/api/v1/forecast/widget', {
        headers: { Authorization: `Bearer ${RAW_TOKEN}` },
      }),
      env
    );
    expect(w1.status).toBe(200);
    const etag = w1.headers.get('ETag');
    expect(etag).toBeTruthy();

    const w2 = await worker.fetch(
      new Request('https://example.com/api/v1/forecast/widget', {
        headers: {
          Authorization: `Bearer ${RAW_TOKEN}`,
          'If-None-Match': etag!,
        },
      }),
      env
    );
    expect(w2.status).toBe(304);
  });
});
