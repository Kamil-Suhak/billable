import { describe, it, expect, beforeEach } from 'vitest';
import type { D1Database, R2Bucket } from '@cloudflare/workers-types';
import worker from '../src/index';
import type { Env, LiveStatusResponse, StatusResponse } from '../src/types';
import { hashDeviceToken } from '../src/auth';
import { DEFAULT_USER_ID } from '../src/clock';
import {
  buildLiveEtag,
  computeLiveMetrics,
  computePaceStatus,
  createLiveStreamResponse,
  DEFAULT_STREAM_MAX_EVENTS,
  getLiveStatus,
  matchesIfNoneMatch,
  MIN_STREAM_INTERVAL_MS,
  resolveLiveStreamParams,
} from '../src/live';
import { MockD1Database } from './mock-d1';

function createMockBucket(files: Record<string, string>): R2Bucket {
  return {
    async get(key: string) {
      if (!(key in files)) return null;
      const content = files[key];
      return {
        async text() {
          return content;
        },
      };
    },
  } as unknown as R2Bucket;
}

describe('Billable 2.0 Live Status', () => {
  let mockDb: MockD1Database;
  let env: Env;
  const validToken = 'live-test-device-token';

  beforeEach(async () => {
    mockDb = new MockD1Database();
    const tokenHash = await hashDeviceToken(validToken);

    mockDb.devices.push({
      id: 'dev-live-1',
      name: 'Desktop CLI',
      token_hash: tokenHash,
      enabled: 1,
      created_at_utc: '2026-10-01T00:00:00.000Z',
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
      signal?: AbortSignal;
    } = {}
  ): Request {
    const {
      method = 'GET',
      token = validToken,
      body,
      headers: customHeaders,
      signal,
    } = options;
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
      signal,
    });
  }

  describe('Pure live metrics & pace calculations', () => {
    it('computes idle pace when clocked out', () => {
      const pace = computePaceStatus({
        state: 'clocked_out',
        elapsedSeconds: 0,
        remainingTargetSeconds: null,
        monthSeconds: 40 * 3600,
        monthlyGoalHours: 80,
      });
      expect(pace).toBe('idle');
    });

    it('computes on_track, near_target, and overtime pace statuses', () => {
      expect(
        computePaceStatus({
          state: 'clocked_in',
          elapsedSeconds: 3600,
          remainingTargetSeconds: 3 * 3600,
          monthSeconds: 20 * 3600,
          monthlyGoalHours: 80,
        })
      ).toBe('on_track');

      expect(
        computePaceStatus({
          state: 'clocked_in',
          elapsedSeconds: 3 * 3600 + 30 * 60,
          remainingTargetSeconds: 30 * 60,
          monthSeconds: 20 * 3600,
          monthlyGoalHours: 80,
        })
      ).toBe('near_target');

      expect(
        computePaceStatus({
          state: 'clocked_in',
          elapsedSeconds: 8 * 3600 + 60,
          remainingTargetSeconds: null,
          monthSeconds: 20 * 3600,
          monthlyGoalHours: 80,
        })
      ).toBe('overtime');

      expect(
        computePaceStatus({
          state: 'clocked_in',
          elapsedSeconds: 1800,
          remainingTargetSeconds: 3 * 3600,
          monthSeconds: 80 * 3600 + 60,
          monthlyGoalHours: 80,
        })
      ).toBe('overtime');
    });

    it('computes targetProgress, remainingTargetSeconds, and clamped monthProgress', () => {
      const now = new Date('2026-10-10T11:30:00.000Z');
      const metrics = computeLiveMetrics({
        state: 'clocked_in',
        activeSince: '2026-10-10T08:00:00.000Z',
        targetClockOutUtc: '2026-10-10T12:00:00.000Z',
        monthSeconds: 60 * 3600,
        monthlyGoalHours: 80,
        now,
      });

      expect(metrics.elapsedSeconds).toBe(3.5 * 3600);
      expect(metrics.remainingTargetSeconds).toBe(30 * 60);
      expect(metrics.targetProgress).toBe(0.875);
      expect(metrics.monthProgress).toBe(0.75);
      expect(metrics.paceStatus).toBe('near_target');
    });

    it('clamps monthProgress at 1.0 when monthly hours exceed goal', () => {
      const now = new Date('2026-10-10T10:00:00.000Z');
      const metrics = computeLiveMetrics({
        state: 'clocked_out',
        activeSince: null,
        targetClockOutUtc: null,
        monthSeconds: 95 * 3600,
        monthlyGoalHours: 80,
        now,
      });

      expect(metrics.elapsedSeconds).toBe(0);
      expect(metrics.remainingTargetSeconds).toBeNull();
      expect(metrics.targetProgress).toBeNull();
      expect(metrics.monthProgress).toBe(1);
      expect(metrics.paceStatus).toBe('idle');
    });

    it('matches weak and strong ETag headers cleanly', () => {
      const etag = buildLiveEtag({
        version: 4,
        state: 'clocked_in',
        serverTime: '2026-10-10T10:00:15.000Z',
        targetClockOutUtc: '2026-10-10T16:00:00.000Z',
      });

      expect(etag).toMatch(/^W\/"4-clocked_in-\d+-2026-10-10T16:00:00\.000Z"$/);
      expect(matchesIfNoneMatch(etag, etag)).toBe(true);
      expect(matchesIfNoneMatch(etag.replace(/^W\//, ''), etag)).toBe(true);
      expect(matchesIfNoneMatch(`"other", ${etag}`, etag)).toBe(true);
      expect(matchesIfNoneMatch('*', etag)).toBe(true);
      expect(matchesIfNoneMatch('W/"3-clocked_out-0-none"', etag)).toBe(false);
    });
  });

  describe('EventSource additions (cli & desktop_widget) and activeLocation', () => {
    it('accepts cli and desktop_widget sources for clock-in and clock-out', async () => {
      const clockInRes = await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: {
            requestId: 'req-cli-in',
            source: 'cli',
            location: 'in-office',
            targetMinutes: 240,
          },
        }),
        env
      );
      expect(clockInRes.status).toBe(200);

      const statusRes = await worker.fetch(createRequest('/api/v1/status'), env);
      expect(statusRes.status).toBe(200);
      const status = (await statusRes.json()) as StatusResponse;
      expect(status.state).toBe('clocked_in');
      expect(status.activeLocation).toBe('in-office');
      expect(status.latestEvent?.location).toBe('in-office');

      const clockOutRes = await worker.fetch(
        createRequest('/api/v1/clock-out', {
          method: 'POST',
          body: {
            requestId: 'req-widget-out',
            source: 'desktop_widget',
          },
        }),
        env
      );
      expect(clockOutRes.status).toBe(200);

      const afterStatusRes = await worker.fetch(createRequest('/api/v1/status'), env);
      const afterStatus = (await afterStatusRes.json()) as StatusResponse;
      expect(afterStatus.state).toBe('clocked_out');
      expect(afterStatus.activeLocation).toBeNull();
    });

    it('defaults activeLocation to remote when clock_in event has no location', async () => {
      mockDb.workState.set(DEFAULT_USER_ID, {
        user_id: DEFAULT_USER_ID,
        state: 'clocked_in',
        active_since_utc: '2026-10-10T08:00:00.000Z',
        target_clock_out_utc: null,
        version: 1,
        updated_at_utc: '2026-10-10T08:00:00.000Z',
      });
      mockDb.events.push({
        id: 'evt-legacy-1',
        request_id: 'req-legacy-1',
        user_id: DEFAULT_USER_ID,
        device_id: 'dev-live-1',
        event_type: 'clock_in',
        source: 'flutter_app',
        occurred_at_utc: '2026-10-10T08:00:00.000Z',
        created_at_utc: '2026-10-10T08:00:00.000Z',
        reason: null,
      });

      const live = await getLiveStatus(
        env.DB,
        undefined,
        DEFAULT_USER_ID,
        new Date('2026-10-10T09:00:00.000Z')
      );
      expect(live.activeLocation).toBe('remote');
      expect(live.latestEvent?.location).toBe('remote');
    });
  });

  describe('GET /api/v1/live endpoint & ETag caching', () => {
    it('returns full LiveStatusResponse with custom contract profile monthlyGoalHours', async () => {
      env.REPORTS_BUCKET = createMockBucket({
        'templates/contract-profile.json': JSON.stringify({
          contractorName: 'Test Dev',
          contractDate: '2026-01-01',
          hourlyRatePln: 100,
          monthlyHours: 100,
        }),
      });

      mockDb.workState.set(DEFAULT_USER_ID, {
        user_id: DEFAULT_USER_ID,
        state: 'clocked_in',
        active_since_utc: '2026-10-12T08:00:00.000Z',
        target_clock_out_utc: '2026-10-12T16:00:00.000Z',
        version: 3,
        updated_at_utc: '2026-10-12T08:00:00.000Z',
      });
      mockDb.events.push({
        id: 'evt-in-1',
        request_id: 'req-in-1',
        user_id: DEFAULT_USER_ID,
        device_id: 'dev-live-1',
        event_type: 'clock_in',
        source: 'cli',
        occurred_at_utc: '2026-10-12T08:00:00.000Z',
        created_at_utc: '2026-10-12T08:00:00.000Z',
        reason: null,
        location: 'in-office',
      });

      const live = await getLiveStatus(
        env.DB,
        env.REPORTS_BUCKET,
        DEFAULT_USER_ID,
        new Date('2026-10-12T12:00:00.000Z')
      );

      expect(live.state).toBe('clocked_in');
      expect(live.activeLocation).toBe('in-office');
      expect(live.version).toBe(3);
      expect(live.elapsedSeconds).toBe(4 * 3600);
      expect(live.remainingTargetSeconds).toBe(4 * 3600);
      expect(live.targetProgress).toBe(0.5);
      expect(live.todaySeconds).toBe(4 * 3600);
      expect(live.monthSeconds).toBe(4 * 3600);
      expect(live.monthlyGoalHours).toBe(100);
      expect(live.monthProgress).toBe(0.04);
      expect(live.paceStatus).toBe('on_track');
      expect(live.latestEvent?.id).toBe('evt-in-1');
      expect(live.latestEvent?.location).toBe('in-office');
    });

    it('returns ETag header and honors If-None-Match with 304 Not Modified', async () => {
      const firstRes = await worker.fetch(createRequest('/api/v1/live'), env);
      expect(firstRes.status).toBe(200);

      const etag = firstRes.headers.get('ETag');
      expect(etag).toBeTruthy();
      expect(etag).toMatch(/^W\/"0-clocked_out-\d+-none"$/);
      expect(firstRes.headers.get('Access-Control-Expose-Headers')).toContain('ETag');
      expect(firstRes.headers.get('Access-Control-Allow-Headers')).toContain('If-None-Match');

      const payload = (await firstRes.json()) as LiveStatusResponse;
      expect(payload.state).toBe('clocked_out');
      expect(payload.monthlyGoalHours).toBe(80);
      expect(payload.paceStatus).toBe('idle');

      const cachedRes = await worker.fetch(
        createRequest('/api/v1/live', {
          headers: { 'If-None-Match': etag! },
        }),
        env
      );
      expect(cachedRes.status).toBe(304);
      expect(cachedRes.headers.get('ETag')).toBe(etag);
      expect(await cachedRes.text()).toBe('');
    });

    it('rejects unauthenticated requests to /api/v1/live with 401', async () => {
      const res = await worker.fetch(createRequest('/api/v1/live', { token: '' }), env);
      expect(res.status).toBe(401);
    });
  });

  describe('GET /api/v1/live/stream SSE endpoint', () => {
    it('rejects unauthenticated requests with 401', async () => {
      const res = await worker.fetch(
        createRequest('/api/v1/live/stream?once=1', { token: '' }),
        env
      );
      expect(res.status).toBe(401);
    });

    it('streams retry directive and initial status SSE event cleanly', async () => {
      const clockInRes = await worker.fetch(
        createRequest('/api/v1/clock-in', {
          method: 'POST',
          body: {
            requestId: 'req-sse-1',
            source: 'desktop_widget',
            location: 'remote',
          },
        }),
        env
      );
      expect(clockInRes.status).toBe(200);

      const res = await worker.fetch(createRequest('/api/v1/live/stream?once=1'), env);
      expect(res.status).toBe(200);
      expect(res.headers.get('Content-Type')).toContain('text/event-stream');

      const body = await res.text();
      expect(body).toContain('retry: 5000\n\n');
      expect(body).toContain('event: status\n');
      expect(body).toContain('id: 1\n');

      const dataLine = body
        .split('\n')
        .find((line) => line.startsWith('data: '));
      expect(dataLine).toBeTruthy();

      const parsed = JSON.parse(dataLine!.slice(6)) as LiveStatusResponse;
      expect(parsed.state).toBe('clocked_in');
      expect(parsed.activeLocation).toBe('remote');
      expect(parsed.version).toBe(1);
    });

    it('defaults to 12 events without ?once=1 and enforces a 1000ms HTTP interval floor', async () => {
      const defaultParams = resolveLiveStreamParams(
        new URL('https://billable.local/api/v1/live/stream')
      );
      expect(defaultParams.maxEvents).toBe(DEFAULT_STREAM_MAX_EVENTS);
      expect(defaultParams.maxEvents).toBe(12);
      expect(defaultParams.intervalMs).toBe(5000);

      const flooredParams = resolveLiveStreamParams(
        new URL('https://billable.local/api/v1/live/stream?intervalMs=10&maxEvents=999')
      );
      expect(flooredParams.intervalMs).toBe(MIN_STREAM_INTERVAL_MS);
      expect(flooredParams.intervalMs).toBe(1000);
      expect(flooredParams.maxEvents).toBe(60);

      const onceParams = resolveLiveStreamParams(
        new URL('https://billable.local/api/v1/live/stream?once=1&maxEvents=10')
      );
      expect(onceParams.maxEvents).toBe(1);

      // Verify default 12-event streaming end-to-end using internal test minIntervalMs override
      const defaultStreamRes = await createLiveStreamResponse(
        createRequest('/api/v1/live/stream?intervalMs=1'),
        env,
        DEFAULT_USER_ID,
        {},
        undefined,
        { minIntervalMs: 1 }
      );
      expect(defaultStreamRes.status).toBe(200);
      const defaultBody = await defaultStreamRes.text();
      const defaultEvents = defaultBody.match(/event: status\n/g) ?? [];
      expect(defaultEvents.length).toBe(12);
    });

    it('supports bounded multi-event streaming and honors AbortSignal cleanly', async () => {
      const res = await createLiveStreamResponse(
        createRequest('/api/v1/live/stream?maxEvents=2&intervalMs=15'),
        env,
        DEFAULT_USER_ID,
        {},
        undefined,
        { minIntervalMs: 10 }
      );
      expect(res.status).toBe(200);
      const body = await res.text();
      const events = body.match(/event: status\n/g) ?? [];
      expect(events.length).toBe(2);

      const controller = new AbortController();
      const abortRes = await worker.fetch(
        createRequest('/api/v1/live/stream?maxEvents=10&intervalMs=5000', {
          signal: controller.signal,
        }),
        env
      );
      expect(abortRes.status).toBe(200);
      controller.abort();
      const abortedText = await abortRes.text();
      expect(abortedText).toContain('event: status');
    });
  });
});
