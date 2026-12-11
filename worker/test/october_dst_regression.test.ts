import { describe, expect, it } from 'vitest';
import type { D1Database } from '@cloudflare/workers-types';
import {
  getWarsawMonthRangeUtc,
  warsawWallClockToUtc,
} from '../src/status';
import { handleGetEvents } from '../src/events';
import { MockD1Database } from './mock-d1';
import { DEFAULT_USER_ID } from '../src/clock';

describe('October shift history & Europe/Warsaw DST boundaries', () => {
  it('computes exact October 2026 Warsaw month range across CEST->CET fallback', () => {
    const range = getWarsawMonthRangeUtc(2026, 10);
    expect(range.monthString).toBe('2026-10');
    expect(range.daysInMonth).toBe(31);
    // Oct 1 00:00 CEST (UTC+2) -> Sep 30 22:00 UTC
    expect(range.startIso).toBe('2026-09-30T22:00:00.000Z');
    // Nov 1 00:00 CET (UTC+1) -> Oct 31 23:00 UTC
    expect(range.endIso).toBe('2026-10-31T23:00:00.000Z');
    // October has 31 * 24 + 1 = 745 hours due to fall-back DST
    const durationHours =
      (Date.parse(range.endIso) - Date.parse(range.startIso)) / (1000 * 60 * 60);
    expect(durationHours).toBe(745);
  });

  it('resolves Warsaw wall-clock times accurately during March spring-forward and October fall-back', () => {
    // March 29, 2026 01:30 CET (30 min before spring-forward at 01:00 UTC)
    expect(warsawWallClockToUtc(2026, 3, 29, 1, 30, 0).toISOString()).toBe(
      '2026-03-29T00:30:00.000Z'
    );
    // March 29, 2026 03:30 CEST (after spring-forward)
    expect(warsawWallClockToUtc(2026, 3, 29, 3, 30, 0).toISOString()).toBe(
      '2026-03-29T01:30:00.000Z'
    );
    // October 25, 2026 00:00 CEST (before fall-back)
    expect(warsawWallClockToUtc(2026, 10, 25, 0, 0, 0).toISOString()).toBe(
      '2026-10-24T22:00:00.000Z'
    );
    // October 25, 2026 03:30 CET (after fall-back)
    expect(warsawWallClockToUtc(2026, 10, 25, 3, 30, 0).toISOString()).toBe(
      '2026-10-25T02:30:00.000Z'
    );
  });

  it('returns October 1 early-morning CEST and October 25 DST shifts within a 3-month Dec query', async () => {
    const mockDb = new MockD1Database();
    const db = mockDb as unknown as D1Database;
    const eventsToSeed = [
      // Oct 1, 2026 00:30 Warsaw (CEST) = Sep 30, 2026 22:30 UTC
      {
        id: 'ev-oct-1-in',
        reqId: 'req-oct-1-in',
        type: 'clock_in' as const,
        at: '2026-09-30T22:30:00.000Z',
      },
      {
        id: 'ev-oct-1-out',
        reqId: 'req-oct-1-out',
        type: 'clock_out' as const,
        at: '2026-10-01T06:30:00.000Z',
      },
      // Oct 25, 2026 DST fallback shift
      {
        id: 'ev-oct-25-in',
        reqId: 'req-oct-25-in',
        type: 'clock_in' as const,
        at: '2026-10-25T07:00:00.000Z',
      },
      {
        id: 'ev-oct-25-out',
        reqId: 'req-oct-25-out',
        type: 'clock_out' as const,
        at: '2026-10-25T15:00:00.000Z',
      },
      // Dec 10, 2026 shift
      {
        id: 'ev-dec-10-in',
        reqId: 'req-dec-10-in',
        type: 'clock_in' as const,
        at: '2026-12-10T08:00:00.000Z',
      },
      {
        id: 'ev-dec-10-out',
        reqId: 'req-dec-10-out',
        type: 'clock_out' as const,
        at: '2026-12-10T16:00:00.000Z',
      },
    ];

    for (const ev of eventsToSeed) {
      mockDb.events.push({
        id: ev.id,
        request_id: ev.reqId,
        user_id: DEFAULT_USER_ID,
        device_id: null,
        event_type: ev.type,
        source: 'flutter_app',
        occurred_at_utc: ev.at,
        created_at_utc: ev.at,
        reason: null,
        location: 'remote',
      });
    }

    // Window matching Flutter's 3-month query from Dec 11, 2026 (Oct 1 CEST midnight -> Dec 11 + 3h)
    const url = new URL(
      'https://example.com/api/v1/events?from=2026-09-30T22:00:00.000Z&to=2026-12-11T15:00:00.000Z'
    );
    const events = await handleGetEvents(db, DEFAULT_USER_ID, url);
    expect(events.map((e) => e.id)).toEqual([
      'ev-oct-1-in',
      'ev-oct-1-out',
      'ev-oct-25-in',
      'ev-oct-25-out',
      'ev-dec-10-in',
      'ev-dec-10-out',
    ]);
  });
});
