import { describe, it, expect, beforeEach, vi } from 'vitest';
import worker from '../src/index';
import type { Env } from '../src/types';
import { hashDeviceToken } from '../src/auth';
import { materializeAutoClockOutIfDue } from '../src/clock';
import { MockD1Database } from './mock-d1';
import type { D1Database } from '@cloudflare/workers-types';

describe('Worker End-to-End Integration Suite', () => {
  let mockDb: MockD1Database;
  let env: Env;
  const validToken = 'test-device-token-12345';
  let deviceTokenHash: string;

  beforeEach(async () => {
    mockDb = new MockD1Database();
    deviceTokenHash = await hashDeviceToken(validToken);

    // Seed enabled device
    mockDb.devices.push({
      id: 'dev-1',
      name: 'Android Phone',
      token_hash: deviceTokenHash,
      enabled: 1,
      created_at_utc: new Date().toISOString(),
    });

    env = {
      DB: mockDb as unknown as D1Database,
      DEVICE_TOKEN_PEPPER: '',
    };
  });

  function createRequest(
    path: string,
    options: {
      method?: string;
      token?: string;
      body?: unknown;
      headers?: Record<string, string>;
    } = {}
  ): Request {
    const { method = 'GET', token = validToken, body, headers: customHeaders } = options;
    const headers: Record<string, string> = { ...customHeaders };
    if (token) {
      headers['Authorization'] = `Bearer ${token}`;
    }
    if (body) {
      headers['Content-Type'] = 'application/json';
    }

    return new Request(`https://billable.local${path}`, {
      method,
      headers,
      body: body ? JSON.stringify(body) : undefined,
    });
  }

  describe('Authentication Enforcement', () => {
    it('rejects requests without Authorization header with 401', async () => {
      const req = createRequest('/api/v1/status', { token: '' });
      const res = await worker.fetch(req, env);
      expect(res.status).toBe(401);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('UNAUTHORIZED');
    });

    it('rejects unauthenticated unknown routes with 401 instead of 404', async () => {
      const req = createRequest('/api/v1/does-not-exist', { token: '' });
      const res = await worker.fetch(req, env);
      expect(res.status).toBe(401);
    });

    it('rejects requests with an unknown token with 401', async () => {
      const req = createRequest('/api/v1/status', { token: 'wrong-token' });
      const res = await worker.fetch(req, env);
      expect(res.status).toBe(401);
    });

    it('rejects requests from a disabled device with 403', async () => {
      mockDb.devices[0].enabled = 0;
      const req = createRequest('/api/v1/status');
      const res = await worker.fetch(req, env);
      expect(res.status).toBe(403);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('DEVICE_DISABLED');
    });
  });

  describe('Clock-In, Clock-Out & Idempotency Pipeline', () => {
    it('executes clean clock-in transition from clocked-out', async () => {
      const req = createRequest('/api/v1/clock-in', {
        method: 'POST',
        body: { requestId: 'req-in-1', source: 'flutter_app' },
      });

      const res = await worker.fetch(req, env);
      expect(res.status).toBe(200);

      const data = await res.json() as {
        state: string;
        changed: boolean;
        activeSince: string | null;
      };
      expect(data.state).toBe('clocked_in');
      expect(data.changed).toBe(true);
      expect(data.activeSince).toBeDefined();

      // Verify D1 state
      expect(mockDb.events).toHaveLength(1);
      expect(mockDb.events[0].event_type).toBe('clock_in');
      expect(mockDb.events[0].source).toBe('flutter_app');
      expect(mockDb.events[0].location).toBe('remote');
      expect(mockDb.workState.get('default-user')?.state).toBe('clocked_in');
    });

    it('stores selected in-office location on clock-in', async () => {
      const req = createRequest('/api/v1/clock-in', {
        method: 'POST',
        body: { requestId: 'req-in-office', source: 'flutter_app', location: 'in-office' },
      });

      const res = await worker.fetch(req, env);
      expect(res.status).toBe(200);
      expect(mockDb.events).toHaveLength(1);
      expect(mockDb.events[0].location).toBe('in-office');
    });

    it('returns changed: false when clocking in while already clocked in', async () => {
      // 1. Clock in
      await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-1', source: 'flutter_app' },
        }),
        env
      );

      // 2. Second clock in with new requestId
      const req2 = createRequest('/api/v1/clock-in', {
        method: 'POST',
        body: { requestId: 'req-in-2', source: 'android_widget' },
      });
      const res2 = await worker.fetch(req2, env);
      expect(res2.status).toBe(200);

      const data2 = await res2.json() as { state: string; changed: boolean };
      expect(data2.state).toBe('clocked_in');
      expect(data2.changed).toBe(false);

      // Should not insert a second event
      expect(mockDb.events).toHaveLength(1);
    });

    it('replays cached response when repeating identical requestId (idempotency)', async () => {
      const reqBody = { requestId: 'req-idempotent-1', source: 'flutter_app' };

      // First call
      const res1 = await worker.fetch(
        createRequest('/api/v1/clock-in', { method: 'POST', body: reqBody }),
        env
      );
      const data1 = await res1.json() as { changed: boolean };
      expect(data1.changed).toBe(true);

      // Duplicate call with exact same requestId
      const res2 = await worker.fetch(
        createRequest('/api/v1/clock-in', { method: 'POST', body: reqBody }),
        env
      );
      const data2 = await res2.json() as { changed: boolean };

      expect(data2).toEqual(data1);
      expect(mockDb.events).toHaveLength(1);
    });

    it('executes clean clock-out transition from clocked-in', async () => {
      // Clock in first
      await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-1', source: 'flutter_app' },
        }),
        env
      );

      // Clock out
      const reqOut = createRequest('/api/v1/clock-out', {
        method: 'POST',
        body: { requestId: 'req-out-1', source: 'android_widget' },
      });
      const resOut = await worker.fetch(reqOut, env);
      expect(resOut.status).toBe(200);

      const dataOut = await resOut.json() as {
        state: string;
        changed: boolean;
        activeSince: string | null;
      };
      expect(dataOut.state).toBe('clocked_out');
      expect(dataOut.changed).toBe(true);
      expect(dataOut.activeSince).toBeNull();

      expect(mockDb.events).toHaveLength(2);
      expect(mockDb.events[1].event_type).toBe('clock_out');
      expect(mockDb.workState.get('default-user')?.state).toBe('clocked_out');
    });

    it('returns changed: false when clocking out while already clocked out', async () => {
      const reqOut = createRequest('/api/v1/clock-out', {
        method: 'POST',
        body: { requestId: 'req-out-noop', source: 'flutter_app' },
      });
      const resOut = await worker.fetch(reqOut, env);
      expect(resOut.status).toBe(200);

      const dataOut = await resOut.json() as { state: string; changed: boolean };
      expect(dataOut.state).toBe('clocked_out');
      expect(dataOut.changed).toBe(false);
      expect(mockDb.events).toHaveLength(0);
    });
  });

  describe('Status & Events Queries', () => {
    it('returns authoritative status matching work_state', async () => {
      const res = await worker.fetch(createRequest('/api/v1/status'), env);
      expect(res.status).toBe(200);
      const data = await res.json() as {
        state: string;
        todaySeconds: number;
        monthSeconds: number;
        serverTime: string;
      };
      expect(data.state).toBe('clocked_out');
      expect(data.todaySeconds).toBe(0);
      expect(data.monthSeconds).toBe(0);
      expect(data.serverTime).toBeDefined();
    });

    it('queries events within valid date range', async () => {
      // Seed an event
      mockDb.events.push({
        id: 'ev-1',
        request_id: 'r-seed',
        user_id: 'default-user',
        device_id: 'dev-1',
        event_type: 'clock_in',
        source: 'flutter_app',
        occurred_at_utc: '2026-10-02T10:00:00.000Z',
        created_at_utc: '2026-10-02T10:00:00.000Z',
        reason: null,
      });

      const res = await worker.fetch(
        createRequest('/api/v1/events?from=2026-10-01T00:00:00Z&to=2026-10-05T00:00:00Z'),
        env
      );
      expect(res.status).toBe(200);
      const list = await res.json() as unknown[];
      expect(list).toHaveLength(1);
    });

    it('rejects events query when range exceeds 93 days', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/events?from=2026-01-01T00:00:00Z&to=2026-06-01T00:00:00Z'),
        env
      );
      expect(res.status).toBe(400);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('INVALID_DATE_RANGE');
    });
  });

  describe('Removed Admin Surface & Shift Target Auto-Stop', () => {
    it('returns 404 for removed /api/v1/admin/events/manual endpoint', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/admin/events/manual', {
          method: 'POST',
          body: {
            clockInAt: '2026-10-01T08:00:00Z',
            clockOutAt: '2026-10-01T16:00:00Z',
            reason: 'Removed endpoint check',
            requestId: 'req-removed-admin',
          },
        }),
        env
      );
      expect(res.status).toBe(404);
    });

    it('rejects admin_manual source on /api/v1/clock-in', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-admin-src', source: 'admin_manual' },
        }),
        env
      );
      expect(res.status).toBe(400);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('INVALID_SOURCE');
    });

    it('stores targetClockOutUtc on clock-in and adjusts it via PATCH /api/v1/shift/target', async () => {
      vi.useFakeTimers();
      try {
        vi.setSystemTime(new Date('2026-11-10T09:00:15.000Z'));

        const clockInRes = await worker.fetch(
          createRequest('/api/v1/clock-in', {
            method: 'POST',
            body: {
              requestId: 'req-target-in',
              source: 'flutter_app',
              targetMinutes: 120,
              location: 'in-office',
            },
          }),
          env
        );
        expect(clockInRes.status).toBe(200);
        const clockInData = await clockInRes.json() as {
          state: string;
          activeSince: string;
          targetClockOutUtc: string | null;
        };
        expect(clockInData.state).toBe('clocked_in');
        expect(clockInData.activeSince).toBe('2026-11-10T09:00:00.000Z');
        expect(clockInData.targetClockOutUtc).toBe('2026-11-10T11:00:00.000Z');

        // Nudge +10m -> 11:10
        const plusRes = await worker.fetch(
          createRequest('/api/v1/shift/target', {
            method: 'PATCH',
            body: { deltaMinutes: 10 },
          }),
          env
        );
        expect(plusRes.status).toBe(200);
        const plusData = await plusRes.json() as { targetClockOutUtc: string | null };
        expect(plusData.targetClockOutUtc).toBe('2026-11-10T11:10:00.000Z');

        // Advance to 10:56; nudge -20m would land at 10:50 (in the past) -> clamps at nowMinute + 1m (10:57)
        vi.setSystemTime(new Date('2026-11-10T10:56:40.000Z'));
        const clampRes = await worker.fetch(
          createRequest('/api/v1/shift/target', {
            method: 'PATCH',
            body: { deltaMinutes: -20 },
          }),
          env
        );
        expect(clampRes.status).toBe(200);
        const clampData = await clampRes.json() as {
          state: string;
          targetClockOutUtc: string | null;
        };
        expect(clampData.state).toBe('clocked_in');
        expect(clampData.targetClockOutUtc).toBe('2026-11-10T10:57:00.000Z');

        // Clear target -> open-ended shift
        const clearRes = await worker.fetch(
          createRequest('/api/v1/shift/target', {
            method: 'PATCH',
            body: { targetMinutes: null },
          }),
          env
        );
        expect(clearRes.status).toBe(200);
        const clearData = await clearRes.json() as { targetClockOutUtc: string | null };
        expect(clearData.targetClockOutUtc).toBeNull();

        // Incremental delta while no target set fails cleanly
        const noTargetRes = await worker.fetch(
          createRequest('/api/v1/shift/target', {
            method: 'PATCH',
            body: { deltaMinutes: 10 },
          }),
          env
        );
        expect(noTargetRes.status).toBe(400);

        // Set custom targetMinutes (180 -> 09:00 + 3h = 12:00)
        const customRes = await worker.fetch(
          createRequest('/api/v1/shift/target', {
            method: 'PATCH',
            body: { targetMinutes: 180 },
          }),
          env
        );
        expect(customRes.status).toBe(200);
        const customData = await customRes.json() as { targetClockOutUtc: string | null };
        expect(customData.targetClockOutUtc).toBe('2026-11-10T12:00:00.000Z');
      } finally {
        vi.useRealTimers();
      }
    });

    it('rejects PATCH /api/v1/shift/target when clocked out or exceeding 24h', async () => {
      const outRes = await worker.fetch(
        createRequest('/api/v1/shift/target', {
          method: 'PATCH',
          body: { targetMinutes: 60 },
        }),
        env
      );
      expect(outRes.status).toBe(409);

      vi.useFakeTimers();
      try {
        vi.setSystemTime(new Date('2026-11-10T08:00:00.000Z'));
        await worker.fetch(
          createRequest('/api/v1/clock-in', {
            method: 'POST',
            body: {
              requestId: 'req-max-target',
              source: 'flutter_app',
              targetMinutes: 1440,
            },
          }),
          env
        );

        const overRes = await worker.fetch(
          createRequest('/api/v1/shift/target', {
            method: 'PATCH',
            body: { deltaMinutes: 10 },
          }),
          env
        );
        expect(overRes.status).toBe(400);
      } finally {
        vi.useRealTimers();
      }
    });

    it('materializes auto-stop cleanly when target is reached, handles concurrent calls and subsequent clock actions', async () => {
      vi.useFakeTimers();
      try {
        vi.setSystemTime(new Date('2026-11-10T09:00:00.000Z'));
        await worker.fetch(
          createRequest('/api/v1/clock-in', {
            method: 'POST',
            body: {
              requestId: 'req-auto-in',
              source: 'android_widget',
              targetMinutes: 120,
              location: 'in-office',
            },
          }),
          env
        );

        // Advance past target (11:00 -> 14:30)
        vi.setSystemTime(new Date('2026-11-10T14:30:00.000Z'));

        // Concurrent materialization should insert only ONE synthetic clock_out event
        const results = await Promise.all([
          materializeAutoClockOutIfDue(mockDb as unknown as D1Database),
          materializeAutoClockOutIfDue(mockDb as unknown as D1Database),
        ]);
        expect(results.filter(Boolean)).toHaveLength(1);
        expect(mockDb.events).toHaveLength(2);

        const autoOut = mockDb.events[1];
        expect(autoOut.event_type).toBe('clock_out');
        expect(autoOut.occurred_at_utc).toBe('2026-11-10T11:00:00.000Z');
        expect(autoOut.source).toBe('android_widget');
        expect(autoOut.device_id).toBe('dev-1');
        expect(autoOut.location).toBe('in-office');
        expect(autoOut.reason).toBe('Auto-stopped at target');

        // Subsequent GET /status shows clocked_out and accurate 2h duration
        const statusRes = await worker.fetch(createRequest('/api/v1/status'), env);
        expect(statusRes.status).toBe(200);
        const statusData = await statusRes.json() as {
          state: string;
          targetClockOutUtc: string | null;
          todaySeconds: number;
          latestEvent: { id: string; eventType: string } | null;
        };
        expect(statusData.state).toBe('clocked_out');
        expect(statusData.targetClockOutUtc).toBeNull();
        expect(statusData.todaySeconds).toBe(2 * 3600);
        expect(statusData.latestEvent?.eventType).toBe('clock_out');

        // Tapping manual clock-out after auto-stop returns changed: false with latestEvent pointing to auto-stop
        const lateOutRes = await worker.fetch(
          createRequest('/api/v1/clock-out', {
            method: 'POST',
            body: { requestId: 'req-late-out', source: 'flutter_app' },
          }),
          env
        );
        expect(lateOutRes.status).toBe(200);
        const lateOutData = await lateOutRes.json() as {
          changed: boolean;
          latestEvent?: { id: string; eventType: string };
        };
        expect(lateOutData.changed).toBe(false);
        expect(lateOutData.latestEvent?.id).toBe(autoOut.id);

        // Fresh clock-in immediately starts a new shift after auto-stop
        const nextInRes = await worker.fetch(
          createRequest('/api/v1/clock-in', {
            method: 'POST',
            body: { requestId: 'req-next-in', source: 'flutter_app', targetMinutes: 60 },
          }),
          env
        );
        expect(nextInRes.status).toBe(200);
        const nextInData = await nextInRes.json() as {
          state: string;
          changed: boolean;
          targetClockOutUtc: string | null;
        };
        expect(nextInData.state).toBe('clocked_in');
        expect(nextInData.changed).toBe(true);
        expect(nextInData.targetClockOutUtc).toBe('2026-11-10T15:30:00.000Z');
      } finally {
        vi.useRealTimers();
      }
    });

    it('runs auto-stop materialization before scheduled monthly report generation', async () => {
      vi.useFakeTimers();
      try {
        vi.setSystemTime(new Date('2026-11-10T09:00:00.000Z'));
        await worker.fetch(
          createRequest('/api/v1/clock-in', {
            method: 'POST',
            body: { requestId: 'req-sched-in', source: 'flutter_app', targetMinutes: 60 },
          }),
          env
        );

        vi.setSystemTime(new Date('2026-11-10T12:00:00.000Z'));
        const pending: Promise<unknown>[] = [];
        await worker.scheduled(
          { cron: '0 6 1 * *', scheduledTime: Date.now() },
          env,
          { waitUntil: (p: Promise<unknown>) => pending.push(p) }
        );
        await Promise.all(pending);

        expect(mockDb.events).toHaveLength(2);
        expect(mockDb.events[1].occurred_at_utc).toBe('2026-11-10T10:00:00.000Z');
        expect(mockDb.workState.get('default-user')?.state).toBe('clocked_out');
      } finally {
        vi.useRealTimers();
      }
    });
  });

  describe('Undo Operation Pipeline', () => {
    it('rejects undo request with invalid body', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/undo', {
          method: 'POST',
          body: { requestId: 'req-undo-invalid' },
        }),
        env
      );
      expect(res.status).toBe(400);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('INVALID_EVENT_ID');
    });

    it('rejects undo when no events exist', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/undo', {
          method: 'POST',
          body: { requestId: 'req-undo-none', eventId: 'non-existent' },
        }),
        env
      );
      expect(res.status).toBe(404);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('NO_EVENTS_FOUND');
    });

    it('reverts clock-in to clocked-out and removes event', async () => {
      // 1. Clock in
      const inRes = await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-undo', source: 'flutter_app' },
        }),
        env
      );
      expect(inRes.status).toBe(200);
      const inData = await inRes.json() as { state: string; eventId?: string };
      expect(mockDb.events).toHaveLength(1);
      const eventId = mockDb.events[0].id;

      // 2. Undo
      const undoRes = await worker.fetch(
        createRequest('/api/v1/undo', {
          method: 'POST',
          body: { requestId: 'req-undo-1', eventId },
        }),
        env
      );
      expect(undoRes.status).toBe(200);
      const undoData = await undoRes.json() as { success: boolean; restoredState: string; activeSince: string | null };
      expect(undoData.success).toBe(true);
      expect(undoData.restoredState).toBe('clocked_out');
      expect(undoData.activeSince).toBeNull();

      // Event should be deleted
      expect(mockDb.events).toHaveLength(0);

      // State should be clocked-out
      const state = mockDb.workState.get('default-user');
      expect(state?.state).toBe('clocked_out');
    });

    it('reverts clock-out back to clocked-in and restores activeSince', async () => {
      // 1. Clock in
      await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-1', source: 'flutter_app' },
        }),
        env
      );
      const inEvent = mockDb.events[0];

      // 2. Clock out
      await worker.fetch(
        createRequest('/api/v1/clock-out', {
          method: 'POST',
          body: { requestId: 'req-out-1', source: 'android_widget' },
        }),
        env
      );
      expect(mockDb.events).toHaveLength(2);
      const outEvent = mockDb.events[1];

      // 3. Undo the clock-out
      const undoRes = await worker.fetch(
        createRequest('/api/v1/undo', {
          method: 'POST',
          body: { requestId: 'req-undo-out', eventId: outEvent.id },
        }),
        env
      );
      expect(undoRes.status).toBe(200);
      const undoData = await undoRes.json() as { success: boolean; restoredState: string; activeSince: string | null };
      expect(undoData.success).toBe(true);
      expect(undoData.restoredState).toBe('clocked_in');
      expect(undoData.activeSince).toBe(inEvent.occurred_at_utc);

      // Only clock-in remains
      expect(mockDb.events).toHaveLength(1);
      expect(mockDb.events[0].id).toBe(inEvent.id);
    });

    it('allows undoing retroactive clock action (-5m offset) based on creation time', async () => {
      const clockInRes = await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-retro', source: 'flutter_app', offsetMinutes: -5 },
        }),
        env
      );
      expect(clockInRes.status).toBe(200);
      const clockInData = await clockInRes.json() as { latestEvent: { id: string; occurredAtUtc: string; createdAtUtc: string } };
      expect(clockInData.latestEvent.createdAtUtc).toBeDefined();

      const undoRes = await worker.fetch(
        createRequest('/api/v1/undo', {
          method: 'POST',
          body: { requestId: 'req-undo-retro', eventId: clockInData.latestEvent.id },
        }),
        env
      );
      expect(undoRes.status).toBe(200);
      const undoData = await undoRes.json() as { success: boolean; restoredState: string };
      expect(undoData.success).toBe(true);
      expect(undoData.restoredState).toBe('clocked_out');
    });

    it('rejects undo if event is not the latest event', async () => {
      await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-first', source: 'flutter_app' },
        }),
        env
      );
      const firstEventId = mockDb.events[0].id;

      await worker.fetch(
        createRequest('/api/v1/clock-out', {
          method: 'POST',
          body: { requestId: 'req-out-second', source: 'flutter_app' },
        }),
        env
      );

      // Attempt to undo the FIRST event instead of the latest
      const res = await worker.fetch(
        createRequest('/api/v1/undo', {
          method: 'POST',
          body: { requestId: 'req-undo-old', eventId: firstEventId },
        }),
        env
      );
      expect(res.status).toBe(409);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('EVENT_MISMATCH');
    });

    it('replays cached response when repeating identical requestId (idempotency)', async () => {
      await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: { requestId: 'req-in-idem', source: 'flutter_app' },
        }),
        env
      );
      const eventId = mockDb.events[0].id;

      const undoBody = { requestId: 'req-undo-idem', eventId };
      const res1 = await worker.fetch(
        createRequest('/api/v1/undo', { method: 'POST', body: undoBody }),
        env
      );
      const data1 = await res1.json();

      const res2 = await worker.fetch(
        createRequest('/api/v1/undo', { method: 'POST', body: undoBody }),
        env
      );
      const data2 = await res2.json();

      expect(data2).toEqual(data1);
    });
  });

  describe('Reports Pipeline & Scheduled Cron', () => {
    it('generates on-demand excel report with correct headers and binary payload', async () => {
      // Seed a shift pair
      mockDb.events.push(
        {
          id: 'ev-rep-in',
          request_id: 'r-in',
          user_id: 'default-user',
          device_id: 'dev-1',
          event_type: 'clock_in',
          source: 'flutter_app',
          occurred_at_utc: '2026-10-01T08:00:00.000Z',
          created_at_utc: '2026-10-01T08:00:00.000Z',
          reason: null,
        },
        {
          id: 'ev-rep-out',
          request_id: 'r-out',
          user_id: 'default-user',
          device_id: 'dev-1',
          event_type: 'clock_out',
          source: 'flutter_app',
          occurred_at_utc: '2026-10-01T16:00:00.000Z',
          created_at_utc: '2026-10-01T16:00:00.000Z',
          reason: null,
        }
      );

      const res = await worker.fetch(
        createRequest('/api/v1/reports/generate', {
          method: 'POST',
          body: {
            startDate: '2026-10-01',
            endDate: '2026-10-31',
            preset: 'formal',
            options: { includeNotes: true },
          },
        }),
        env
      );

      expect(res.status).toBe(200);
      expect(res.headers.get('Content-Type')).toBe(
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
      );
      expect(res.headers.get('Content-Disposition')).toContain('attachment; filename="work-hours-');
      expect(res.headers.get('X-Total-Hours')).toBe('8');
      expect(res.headers.get('X-Total-Shifts')).toBe('1');

      const buffer = await res.arrayBuffer();
      expect(buffer.byteLength).toBeGreaterThan(100);
      const bytes = new Uint8Array(buffer);
      // Verify ZIP magic bytes
      expect(bytes[0]).toBe(0x50);
      expect(bytes[1]).toBe(0x4b);
      expect(bytes[2]).toBe(0x03);
      expect(bytes[3]).toBe(0x04);
    });

    it('generates formal docx contract report for current month with plannedShifts', async () => {
      const { createZipBuffer } = await import('../src/reports/excel_generator');
      const { getCurrentWarsawMonthRangeUtc } = await import('../src/status');
      const currentMonth = getCurrentWarsawMonthRangeUtc(new Date());

      // Seed a recorded shift in the current Warsaw month
      mockDb.events.push(
        {
          id: 'ev-docx-in',
          request_id: 'r-docx-in',
          user_id: 'default-user',
          device_id: 'dev-1',
          event_type: 'clock_in',
          source: 'flutter_app',
          occurred_at_utc: `${currentMonth.monthString}-05T08:00:00.000Z`,
          created_at_utc: `${currentMonth.monthString}-05T08:00:00.000Z`,
          reason: null,
        },
        {
          id: 'ev-docx-out',
          request_id: 'r-docx-out',
          user_id: 'default-user',
          device_id: 'dev-1',
          event_type: 'clock_out',
          source: 'flutter_app',
          occurred_at_utc: `${currentMonth.monthString}-05T12:00:00.000Z`,
          created_at_utc: `${currentMonth.monthString}-05T12:00:00.000Z`,
          reason: null,
        }
      );

      const enc = new TextEncoder();
      const docXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:r><w:t>…………………………………………………………. r.</w:t></w:r></w:p>
    <w:p><w:r><w:t>Nazwisko i imię Zleceniobiorcy: ………………………………………………………………………………………</w:t></w:r></w:p>
    <w:tbl>
      <w:tr><w:tc><w:p><w:r><w:t>Data</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Godziny</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Podpis</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Uwagi</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Zleceniodawca</w:t></w:r></w:p></w:tc></w:tr>
      <w:tr><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc></w:tr>
      <w:tr><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc><w:tc><w:p/></w:tc></w:tr>
    </w:tbl>
  </w:body>
</w:document>`;
      const templateZip = createZipBuffer([
        { path: '[Content_Types].xml', data: enc.encode('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"></Types>') },
        { path: 'word/document.xml', data: enc.encode(docXml) },
        { path: 'word/_rels/document.xml.rels', data: enc.encode('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"></Relationships>') },
      ]);
      const fakePng = new Uint8Array(24);
      fakePng.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a], 0);
      new DataView(fakePng.buffer).setUint32(16, 200, false);
      new DataView(fakePng.buffer).setUint32(20, 60, false);
      const profileJson = JSON.stringify({
        contractorName: 'Jan Testowy',
        contractDate: '01.01.2026',
        hourlyRatePln: 50,
        monthlyHours: 10,
        grossAmountPln: 500,
        issuePlace: 'Wrocław',
      });

      const docxEnv: Env = {
        ...env,
        REPORTS_BUCKET: {
          get: async (key: string) => {
            if (key === 'templates/umowa-zlecenie.docx') {
              return { arrayBuffer: async () => templateZip.buffer } as any;
            }
            if (key === 'templates/contract-profile.json') {
              return { text: async () => profileJson } as any;
            }
            if (key === 'templates/signature.png') {
              return { arrayBuffer: async () => fakePng.buffer } as any;
            }
            return null;
          },
        } as any,
      };

      const res = await worker.fetch(
        createRequest('/api/v1/reports/generate', {
          method: 'POST',
          body: {
            format: 'docx',
            plannedShifts: [
              { date: `${currentMonth.monthString}-28`, durationMinutes: 360 },
            ],
          },
        }),
        docxEnv
      );

      expect(res.status).toBe(200);
      expect(res.headers.get('Content-Type')).toBe(
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
      );
      expect(res.headers.get('Content-Disposition')).toBe(
        `attachment; filename="zalaczniki-umowa-zlecenie-${currentMonth.monthString}.docx"`
      );
      // 4h recorded + 6h planned = 10h across 2 working days
      expect(res.headers.get('X-Total-Hours')).toBe('10');
      expect(res.headers.get('X-Total-Shifts')).toBe('2');
    });

    it('returns 404 for latest report when bucket has no reports', async () => {
      const res = await worker.fetch(createRequest('/api/v1/reports/latest'), env);
      expect(res.status).toBe(404);
      const err = await res.json() as { error: { code: string } };
      expect(err.error.code).toBe('NO_REPORTS_FOUND');
    });

    it('paginates bucket.list in getLatestReport fallback when latest.json is absent', async () => {
      const seenCursors: Array<string | undefined> = [];
      const paginatedEnv: Env = {
        ...env,
        REPORTS_BUCKET: {
          get: async () => null,
          list: async (opts?: { prefix?: string; limit?: number; cursor?: string }) => {
            seenCursors.push(opts?.cursor);
            if (!opts?.cursor) {
              return {
                objects: [
                  {
                    key: 'reports/work-hours-2026-01-full.xlsx',
                    size: 1024,
                    uploaded: new Date('2026-02-01T00:00:00.000Z'),
                  },
                ],
                truncated: true,
                cursor: 'page-2',
              };
            }
            return {
              objects: [
                {
                  key: 'reports/work-hours-2026-09-full.xlsx',
                  size: 4096,
                  uploaded: new Date('2026-10-01T00:00:00.000Z'),
                },
              ],
              truncated: false,
            };
          },
        } as any,
      };

      const res = await worker.fetch(createRequest('/api/v1/reports/latest'), paginatedEnv);
      expect(res.status).toBe(200);
      const data = await res.json() as { filename: string; month: string; sizeBytes: number };
      expect(data.filename).toBe('reports/work-hours-2026-09-full.xlsx');
      expect(data.month).toBe('2026-09');
      expect(data.sizeBytes).toBe(4096);
      expect(seenCursors).toEqual([undefined, 'page-2']);
    });

    it('scheduled cron handler executes successfully without throwing', async () => {
      let waited = false;
      const ctx = {
        waitUntil: (p: Promise<unknown>) => {
          waited = true;
          p.catch(() => {});
        },
      };

      await worker.scheduled(
        { cron: '0 0 1 * *', scheduledTime: Date.now() },
        env,
        ctx as any
      );

      expect(waited).toBe(true);
    });
  });

  describe('Report Download & Storage Hardening', () => {
    it('rejects download when REPORTS_BUCKET is not configured', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/reports/download/work-hours-2026-10-formal.xlsx'),
        env
      );
      expect(res.status).toBe(503);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('STORAGE_NOT_CONFIGURED');
    });

    it('rejects path traversal and directory separators in download filename', async () => {
      const mockBucket: Record<string, Uint8Array> = {};
      const bucketEnv: Env = {
        ...env,
        REPORTS_BUCKET: {
          get: async (key: string) => {
            if (!mockBucket[key]) return null;
            return {
              body: mockBucket[key] as any,
              customMetadata: {},
            } as any;
          },
        } as any,
      };

      const traversalFilenames = [
        '..%2F..%2Fsecrets.json',
        'subfolder/work-hours-2026-10-formal.xlsx',
        '..%5Cwork-hours-2026-10-formal.xlsx',
      ];

      for (const name of traversalFilenames) {
        const res = await worker.fetch(
          createRequest(`/api/v1/reports/download/${name}`),
          bucketEnv
        );
        expect(res.status).toBe(400);
        const data = await res.json() as { error: { code: string } };
        expect(data.error.code).toBe('INVALID_FILENAME');
      }
    });

    it('rejects malformed filenames that do not match report naming convention', async () => {
      const bucketEnv: Env = {
        ...env,
        REPORTS_BUCKET: {
          get: async () => null,
        } as any,
      };

      const invalidNames = [
        'malicious-file.exe',
        'work-hours-notadate-formal.xlsx',
        'work-hours-2026-10.csv',
      ];

      for (const name of invalidNames) {
        const res = await worker.fetch(
          createRequest(`/api/v1/reports/download/${name}`),
          bucketEnv
        );
        expect(res.status).toBe(400);
        const data = await res.json() as { error: { code: string } };
        expect(data.error.code).toBe('INVALID_FILENAME');
      }
    });

    it('returns 404 when valid report filename is not present in bucket', async () => {
      const bucketEnv: Env = {
        ...env,
        REPORTS_BUCKET: {
          get: async () => null,
        } as any,
      };

      const res = await worker.fetch(
        createRequest('/api/v1/reports/download/work-hours-2026-10-formal.xlsx'),
        bucketEnv
      );
      expect(res.status).toBe(404);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('REPORT_NOT_FOUND');
    });

    it('serves report with correct headers and Content-Disposition when present', async () => {
      const samplePayload = new Uint8Array([0x50, 0x4b, 0x03, 0x04, 0x00, 0x01]);
      const mockBucket: Record<string, Uint8Array> = {
        'reports/work-hours-2026-10-formal.xlsx': samplePayload,
      };

      const bucketEnv: Env = {
        ...env,
        REPORTS_BUCKET: {
          get: async (key: string) => {
            if (!mockBucket[key]) return null;
            return {
              body: mockBucket[key] as any,
              customMetadata: { generatedAt: '2026-10-01T00:00:00Z' },
            } as any;
          },
        } as any,
      };

      const res = await worker.fetch(
        createRequest('/api/v1/reports/download/work-hours-2026-10-formal.xlsx'),
        bucketEnv
      );

      expect(res.status).toBe(200);
      expect(res.headers.get('Content-Type')).toBe(
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
      );
      expect(res.headers.get('Content-Disposition')).toBe(
        'attachment; filename="work-hours-2026-10-formal.xlsx"'
      );
      const body = await res.arrayBuffer();
      expect(new Uint8Array(body)).toEqual(samplePayload);
    });
  });

  describe('CORS and Security Headers', () => {
    it('allows same-origin and gated localhost origins and adds security headers', async () => {
      const sameOriginRes = await worker.fetch(
        createRequest('/api/v1/status', {
          headers: {
            Origin: 'https://billable.local',
          },
        }),
        env
      );

      expect(sameOriginRes.status).toBe(200);
      expect(sameOriginRes.headers.get('Access-Control-Allow-Origin')).toBe('https://billable.local');
      expect(sameOriginRes.headers.get('Vary')).toContain('Origin');
      expect(sameOriginRes.headers.get('X-Content-Type-Options')).toBe('nosniff');
      expect(sameOriginRes.headers.get('Referrer-Policy')).toBe('strict-origin-when-cross-origin');
      expect(sameOriginRes.headers.get('Cache-Control')).toContain('no-store');

      // Production worker host should not reflect localhost unless ALLOW_LOCALHOST_CORS is enabled
      const prodLocalhostRes = await worker.fetch(
        createRequest('/api/v1/status', {
          headers: {
            Origin: 'http://localhost:3000',
          },
        }),
        env
      );
      expect(prodLocalhostRes.status).toBe(200);
      expect(prodLocalhostRes.headers.get('Access-Control-Allow-Origin')).toBeNull();

      // Explicitly enabled (e.g. staging) allows localhost dev origins
      const stagingRes = await worker.fetch(
        createRequest('/api/v1/status', {
          headers: {
            Origin: 'http://localhost:3000',
          },
        }),
        { ...env, ALLOW_LOCALHOST_CORS: 'true' }
      );
      expect(stagingRes.status).toBe(200);
      expect(stagingRes.headers.get('Access-Control-Allow-Origin')).toBe('http://localhost:3000');
    });

    it('allows localhost CORS when worker itself is served on localhost', async () => {
      const res = await worker.fetch(
        new Request('http://localhost:8787/api/v1/status', {
          headers: {
            Authorization: `Bearer ${validToken}`,
            Origin: 'http://localhost:3000',
          },
        }),
        env
      );
      expect(res.status).toBe(200);
      expect(res.headers.get('Access-Control-Allow-Origin')).toBe('http://localhost:3000');
    });

    it('does not reflect disallowed third-party origin in Access-Control-Allow-Origin', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/status', {
          headers: {
            Origin: 'https://malicious-external-site.com',
          },
        }),
        env
      );

      expect(res.status).toBe(200);
      expect(res.headers.get('Access-Control-Allow-Origin')).toBeNull();
      expect(res.headers.get('Vary')).toContain('Origin');
    });

    it('responds with 204 to OPTIONS preflight requests', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'OPTIONS',
          headers: {
            Origin: 'http://localhost:8080',
          },
        }),
        { ...env, ALLOW_LOCALHOST_CORS: 'true' }
      );

      expect(res.status).toBe(204);
      expect(res.headers.get('Access-Control-Allow-Origin')).toBe('http://localhost:8080');
      expect(res.headers.get('Access-Control-Allow-Methods')).toContain('POST');
    });

    it('adds Content-Security-Policy and security headers to static asset responses', async () => {
      const assetEnv: Env = {
        ...env,
        ASSETS: {
          fetch: async () =>
            new Response('<html><body>App</body></html>', {
              status: 200,
              headers: { 'Content-Type': 'text/html; charset=utf-8' },
            }),
        } as any,
      };

      const res = await worker.fetch(new Request('https://billable.local/index.html'), assetEnv);

      expect(res.status).toBe(200);
      expect(res.headers.get('Content-Type')).toBe('text/html; charset=utf-8');
      const csp = res.headers.get('Content-Security-Policy') ?? '';
      expect(csp).toContain("default-src 'self'");
      expect(csp).toContain("script-src 'self'");
      expect(csp).toContain("frame-ancestors 'none'");
      expect(res.headers.get('X-Frame-Options')).toBe('DENY');
      expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
      expect(res.headers.get('Referrer-Policy')).toBe('strict-origin-when-cross-origin');
      expect(res.headers.get('Permissions-Policy')).toContain('camera=()');
    });

    it('rejects multi-byte UTF-8 payloads exceeding 64 KB even when UTF-16 length is under 64K', async () => {
      // Each U+20AC Euro sign is 1 UTF-16 code unit but 3 UTF-8 bytes (~90 KB total).
      const largeUnicodePayload = '€'.repeat(30000);
      const rawBody = JSON.stringify({ requestId: 'req-utf8-limit', extra: largeUnicodePayload });
      expect(rawBody.length).toBeLessThan(64 * 1024);
      expect(new TextEncoder().encode(rawBody).byteLength).toBeGreaterThan(64 * 1024);

      const res = await worker.fetch(
        new Request('https://billable.local/api/v1/clock-out', {
          method: 'POST',
          headers: {
            Authorization: `Bearer ${validToken}`,
            'Content-Type': 'application/json',
          },
          body: rawBody,
        }),
        env
      );

      expect(res.status).toBe(413);
      const data = await res.json() as { error: { code: string } };
      expect(data.error.code).toBe('PAYLOAD_TOO_LARGE');
    });
  });
});

