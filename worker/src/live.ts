import type { D1Database, R2Bucket } from '@cloudflare/workers-types';
import type {
  Env,
  LiveStatusResponse,
  PaceStatus,
  WorkState,
} from './types';
import { getStatusSnapshot, getWarsawDateComponents } from './status';
import { getContractProfile } from './reports/report_service';
import { resolveRegimeForDate } from './reports/contract_types';
import { materializeAutoClockOutIfDue } from './clock';

export const DEFAULT_MONTHLY_GOAL_HOURS = 80;
export const NEAR_TARGET_THRESHOLD_SECONDS = 30 * 60;
export const OVERTIME_SHIFT_THRESHOLD_SECONDS = 8 * 3600;
export const DEFAULT_STREAM_MAX_EVENTS = 12;
export const MAX_STREAM_EVENTS = 60;
export const DEFAULT_STREAM_INTERVAL_MS = 5000;
export const MIN_STREAM_INTERVAL_MS = 1000;
export const MAX_STREAM_INTERVAL_MS = 30_000;

export interface LiveStreamOptions {
  /** Overrides the minimum interval floor (for deterministic fast unit tests). */
  minIntervalMs?: number;
}

export function resolveLiveStreamParams(
  url: URL,
  options?: LiveStreamOptions
): { maxEvents: number; intervalMs: number } {
  const onceParam = url.searchParams.get('once');
  const maxEventsParam = url.searchParams.get('maxEvents');
  const intervalParam = url.searchParams.get('intervalMs');

  let maxEvents = DEFAULT_STREAM_MAX_EVENTS;
  if (onceParam === '1' || onceParam === 'true') {
    maxEvents = 1;
  } else if (maxEventsParam !== null) {
    const parsed = parseInt(maxEventsParam, 10);
    if (Number.isFinite(parsed) && parsed >= 1) {
      maxEvents = Math.min(parsed, MAX_STREAM_EVENTS);
    }
  }

  const minIntervalMs = options?.minIntervalMs ?? MIN_STREAM_INTERVAL_MS;
  let intervalMs = DEFAULT_STREAM_INTERVAL_MS;
  if (intervalParam !== null) {
    const parsed = parseInt(intervalParam, 10);
    if (Number.isFinite(parsed) && parsed >= 1) {
      intervalMs = Math.min(MAX_STREAM_INTERVAL_MS, Math.max(minIntervalMs, parsed));
    }
  }

  return { maxEvents, intervalMs };
}

export function computePaceStatus(params: {
  state: WorkState;
  elapsedSeconds: number;
  remainingTargetSeconds: number | null;
  monthSeconds: number;
  monthlyGoalHours: number;
}): PaceStatus {
  const {
    state,
    elapsedSeconds,
    remainingTargetSeconds,
    monthSeconds,
    monthlyGoalHours,
  } = params;

  if (state !== 'clocked_in') {
    return 'idle';
  }

  const monthlyGoalSeconds = monthlyGoalHours * 3600;
  if (
    (monthlyGoalSeconds > 0 && monthSeconds > monthlyGoalSeconds) ||
    (remainingTargetSeconds === null && elapsedSeconds > OVERTIME_SHIFT_THRESHOLD_SECONDS)
  ) {
    return 'overtime';
  }

  if (
    remainingTargetSeconds !== null &&
    remainingTargetSeconds <= NEAR_TARGET_THRESHOLD_SECONDS
  ) {
    return 'near_target';
  }

  return 'on_track';
}

export function computeLiveMetrics(params: {
  state: WorkState;
  activeSince: string | null;
  targetClockOutUtc: string | null;
  monthSeconds: number;
  monthlyGoalHours: number;
  now: Date;
}): {
  elapsedSeconds: number;
  remainingTargetSeconds: number | null;
  targetProgress: number | null;
  monthProgress: number;
  paceStatus: PaceStatus;
} {
  const {
    state,
    activeSince,
    targetClockOutUtc,
    monthSeconds,
    monthlyGoalHours,
    now,
  } = params;

  const nowMs = now.getTime();
  let elapsedSeconds = 0;
  let remainingTargetSeconds: number | null = null;
  let targetProgress: number | null = null;

  if (state === 'clocked_in' && activeSince) {
    const startMs = new Date(activeSince).getTime();
    if (Number.isFinite(startMs)) {
      elapsedSeconds = Math.max(0, Math.floor((nowMs - startMs) / 1000));
    }

    if (targetClockOutUtc) {
      const targetMs = new Date(targetClockOutUtc).getTime();
      if (Number.isFinite(targetMs)) {
        remainingTargetSeconds = Math.max(0, Math.floor((targetMs - nowMs) / 1000));
        if (Number.isFinite(startMs)) {
          const plannedSeconds = Math.floor((targetMs - startMs) / 1000);
          if (plannedSeconds > 0) {
            const rawProgress = elapsedSeconds / plannedSeconds;
            targetProgress = Math.min(1, Math.max(0, Number(rawProgress.toFixed(4))));
          } else {
            targetProgress = 1;
          }
        }
      }
    }
  }

  const monthlyGoalSeconds = monthlyGoalHours * 3600;
  const monthProgress =
    monthlyGoalSeconds > 0
      ? Math.min(1, Math.max(0, Number((monthSeconds / monthlyGoalSeconds).toFixed(4))))
      : 0;

  const paceStatus = computePaceStatus({
    state,
    elapsedSeconds,
    remainingTargetSeconds,
    monthSeconds,
    monthlyGoalHours,
  });

  return {
    elapsedSeconds,
    remainingTargetSeconds,
    targetProgress,
    monthProgress,
    paceStatus,
  };
}

export function buildLiveEtag(live: Pick<LiveStatusResponse, 'version' | 'state' | 'serverTime' | 'targetClockOutUtc'>): string {
  const serverMs = new Date(live.serverTime).getTime();
  const minuteBucket = Number.isFinite(serverMs) ? Math.floor(serverMs / 60_000) : 0;
  const targetPart = live.targetClockOutUtc ?? 'none';
  return `W/"${live.version}-${live.state}-${minuteBucket}-${targetPart}"`;
}

function normalizeWeakEtag(tag: string): string {
  const trimmed = tag.trim();
  return trimmed.startsWith('W/') ? trimmed.slice(2).trim() : trimmed;
}

export function matchesIfNoneMatch(ifNoneMatchHeader: string | null, currentEtag: string): boolean {
  if (!ifNoneMatchHeader) return false;
  const normalizedCurrent = normalizeWeakEtag(currentEtag);

  for (const part of ifNoneMatchHeader.split(',')) {
    const candidate = part.trim();
    if (!candidate) continue;
    if (candidate === '*') return true;
    if (normalizeWeakEtag(candidate) === normalizedCurrent) return true;
  }

  return false;
}

export async function getLiveStatus(
  db: D1Database,
  bucket: R2Bucket | undefined,
  userId: string,
  now: Date = new Date()
): Promise<LiveStatusResponse> {
  const [snapshot, contractProfile] = await Promise.all([
    getStatusSnapshot(db, userId, now),
    getContractProfile(bucket),
  ]);

  const { status, version } = snapshot;
  const currentMonth = getWarsawDateComponents(now).monthString;
  const profileHours = contractProfile
    ? resolveRegimeForDate(contractProfile, currentMonth).monthlyHours
    : undefined;
  const monthlyGoalHours =
    typeof profileHours === 'number' && Number.isFinite(profileHours) && profileHours > 0
      ? profileHours
      : DEFAULT_MONTHLY_GOAL_HOURS;

  const metrics = computeLiveMetrics({
    state: status.state,
    activeSince: status.activeSince,
    targetClockOutUtc: status.targetClockOutUtc,
    monthSeconds: status.monthSeconds,
    monthlyGoalHours,
    now,
  });

  return {
    state: status.state,
    activeLocation: status.activeLocation,
    activeSince: status.activeSince,
    targetClockOutUtc: status.targetClockOutUtc,
    serverTime: status.serverTime,
    version,
    elapsedSeconds: metrics.elapsedSeconds,
    remainingTargetSeconds: metrics.remainingTargetSeconds,
    targetProgress: metrics.targetProgress,
    todaySeconds: status.todaySeconds,
    monthSeconds: status.monthSeconds,
    monthlyGoalHours,
    monthProgress: metrics.monthProgress,
    paceStatus: metrics.paceStatus,
    latestEvent: status.latestEvent ?? null,
  };
}

export function formatSseStatusEvent(live: LiveStatusResponse, includeRetry = false): string {
  const prefix = includeRetry ? 'retry: 5000\n\n' : '';
  return `${prefix}event: status\nid: ${live.version}\ndata: ${JSON.stringify(live)}\n\n`;
}

export async function createLiveStreamResponse(
  request: Request,
  env: Env,
  userId: string,
  standardHeaders: Record<string, string>,
  now?: Date,
  options?: LiveStreamOptions
): Promise<Response> {
  const url = new URL(request.url);
  const { maxEvents, intervalMs } = resolveLiveStreamParams(url, options);

  const initialLive = await getLiveStatus(env.DB, env.REPORTS_BUCKET, userId, now ?? new Date());
  const encoder = new TextEncoder();
  const signal = request.signal;

  let timerId: ReturnType<typeof setTimeout> | null = null;
  let closed = false;
  let sentCount = 0;

  const stream = new ReadableStream<Uint8Array>({
    start(controller) {
      const cleanup = () => {
        if (timerId !== null) {
          clearTimeout(timerId);
          timerId = null;
        }
        signal?.removeEventListener('abort', onAbort);
      };

      const closeStream = () => {
        if (closed) return;
        closed = true;
        cleanup();
        try {
          controller.close();
        } catch {
          // Stream already closed or errored
        }
      };

      const onAbort = () => {
        closeStream();
      };

      signal?.addEventListener('abort', onAbort, { once: true });

      const enqueuePayload = (live: LiveStatusResponse, includeRetry: boolean) => {
        if (closed || signal?.aborted) {
          closeStream();
          return;
        }
        controller.enqueue(encoder.encode(formatSseStatusEvent(live, includeRetry)));
        sentCount += 1;
      };

      enqueuePayload(initialLive, true);

      if (sentCount >= maxEvents || closed || signal?.aborted) {
        closeStream();
        return;
      }

      const scheduleNext = () => {
        if (closed || signal?.aborted || sentCount >= maxEvents) {
          closeStream();
          return;
        }
        timerId = setTimeout(async () => {
          timerId = null;
          if (closed || signal?.aborted) {
            closeStream();
            return;
          }
          try {
            await materializeAutoClockOutIfDue(env.DB, userId);
            const nextLive = await getLiveStatus(env.DB, env.REPORTS_BUCKET, userId);
            enqueuePayload(nextLive, false);
            scheduleNext();
          } catch {
            closeStream();
          }
        }, intervalMs);
      };

      scheduleNext();
    },
    cancel() {
      closed = true;
      if (timerId !== null) {
        clearTimeout(timerId);
        timerId = null;
      }
    },
  });

  return new Response(stream, {
    status: 200,
    headers: {
      ...standardHeaders,
      'Content-Type': 'text/event-stream; charset=utf-8',
      'Cache-Control': 'no-cache, no-transform',
      'Connection': 'keep-alive',
    },
  });
}
