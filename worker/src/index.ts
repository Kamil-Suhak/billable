import type { Env } from './types';
import { AppError, errorResponse, jsonResponse } from './errors';
import { authenticateDevice } from './auth';
import {
  handleClockIn,
  handleClockOut,
  handleSwitchLocation,
  handleUndo,
  handleUpdateTarget,
  materializeAutoClockOutIfDue,
  validateClockRequest,
  validateSwitchLocationRequest,
  validateUndoRequest,
  validateUpdateTargetRequest,
  DEFAULT_USER_ID,
} from './clock';
import { getStatus } from './status';
import {
  buildLiveEtag,
  createLiveStreamResponse,
  getLiveStatus,
  matchesIfNoneMatch,
} from './live';
import { handleGetEvents } from './events';
import {
  validateReportRequest,
  generateReport,
  getLatestReport,
  getContractProfileWithAssets,
  updateContractProfile,
  validateAndPutSignatureAsset,
  validateAndPutTemplateAsset,
  SIGNATURE_ASSET_KEY,
  TEMPLATE_ASSET_KEY,
  DOCX_MIME_TYPE,
  MAX_SIGNATURE_BYTES,
  MAX_TEMPLATE_BYTES,
  runScheduledMonthlyReport,
} from './reports/report_service';
import {
  computeMonthForecast,
  getMonthlyPlan,
  saveMonthlyPlan,
  getWidgetForecast,
  validateForecastRequest,
  validateMonthKey,
  validateSavePlanRequest,
} from './forecast';

const MAX_BODY_BYTES = 64 * 1024; // 64 KB

function getCorrelationId(request: Request): string {
  return request.headers.get('cf-ray') ?? crypto.randomUUID();
}

async function parseJsonBody(request: Request, correlationId: string): Promise<unknown> {
  const contentLength = request.headers.get('content-length');
  if (contentLength && parseInt(contentLength, 10) > MAX_BODY_BYTES) {
    throw new AppError('PAYLOAD_TOO_LARGE', 'Request body exceeds size limit.', 413, correlationId);
  }

  const text = await request.text();
  if (new TextEncoder().encode(text).byteLength > MAX_BODY_BYTES) {
    throw new AppError('PAYLOAD_TOO_LARGE', 'Request body exceeds size limit.', 413, correlationId);
  }

  if (!text.trim()) {
    throw new AppError('VALIDATION_ERROR', 'Request body cannot be empty.', 400, correlationId);
  }

  try {
    return JSON.parse(text);
  } catch {
    throw new AppError('VALIDATION_ERROR', 'Malformed JSON in request body.', 400, correlationId);
  }
}

function safeDecodePathSegment(raw: string, correlationId: string): string {
  try {
    return decodeURIComponent(raw);
  } catch {
    throw new AppError('VALIDATION_ERROR', 'Malformed URL encoding in path segment.', 400, correlationId);
  }
}

async function readBinaryUpload(
  request: Request,
  maxBytes: number,
  correlationId: string
): Promise<Uint8Array> {
  const contentLength = request.headers.get('content-length');
  // Allow slight overhead for multipart framing when checking Content-Length header
  const contentType = request.headers.get('content-type') ?? '';
  const isMultipart = contentType.toLowerCase().includes('multipart/form-data');
  const headerCap = isMultipart ? maxBytes + 64 * 1024 : maxBytes;

  if (contentLength && parseInt(contentLength, 10) > headerCap) {
    throw new AppError('PAYLOAD_TOO_LARGE', `Upload exceeds ${maxBytes} byte limit.`, 413, correlationId);
  }

  if (isMultipart) {
    let formData: FormData;
    try {
      formData = await request.formData();
    } catch {
      throw new AppError('VALIDATION_ERROR', 'Malformed multipart/form-data upload.', 400, correlationId);
    }
    let fileEntry: File | null = null;
    for (const value of formData.values()) {
      if (value instanceof File) {
        fileEntry = value;
        break;
      }
    }
    if (!fileEntry) {
      throw new AppError('VALIDATION_ERROR', 'No file field found in multipart upload.', 400, correlationId);
    }
    if (fileEntry.size > maxBytes) {
      throw new AppError('PAYLOAD_TOO_LARGE', `Upload exceeds ${maxBytes} byte limit.`, 413, correlationId);
    }
    return new Uint8Array(await fileEntry.arrayBuffer());
  }

  const buf = new Uint8Array(await request.arrayBuffer());
  if (buf.byteLength > maxBytes) {
    throw new AppError('PAYLOAD_TOO_LARGE', `Upload exceeds ${maxBytes} byte limit.`, 413, correlationId);
  }
  return buf;
}

function getAllowedOrigin(request: Request, env: Env): string | null {
  const origin = request.headers.get('Origin');
  if (!origin) return null;

  try {
    const originUrl = new URL(origin);
    const requestUrl = new URL(request.url);

    // 1. Same-origin (e.g. Flutter Web hosted on the same worker via ASSETS)
    if (originUrl.origin === requestUrl.origin) {
      return origin;
    }

    // 2. Local development origins (only when explicitly enabled or running locally)
    const allowLocalhost =
      env.ALLOW_LOCALHOST_CORS === 'true' ||
      requestUrl.hostname === 'localhost' ||
      requestUrl.hostname === '127.0.0.1' ||
      requestUrl.hostname === '[::1]';
    if (
      allowLocalhost &&
      (originUrl.hostname === 'localhost' ||
        originUrl.hostname === '127.0.0.1' ||
        originUrl.hostname === '[::1]')
    ) {
      return origin;
    }

    // 3. Configured allowed origins (comma-separated list in env)
    if (env.ALLOWED_ORIGINS) {
      const allowed = env.ALLOWED_ORIGINS.split(',').map((o) => o.trim());
      if (allowed.includes(origin)) {
        return origin;
      }
    }
  } catch {
    return null;
  }

  return null;
}

interface ApiRouteContext {
  request: Request;
  env: Env;
  url: URL;
  pathname: string;
  method: string;
  correlationId: string;
  startTime: number;
  standardHeaders: Record<string, string>;
}

type AuthenticatedRouteHandler = (deviceId: string) => Promise<Response>;

/**
 * Matches an API pathname + method to its authenticated route handler so that
 * every matched endpoint passes through device authentication and lazy
 * auto-clock-out materialization in one uniform place.
 */
function matchAuthenticatedApiRoute(ctx: ApiRouteContext): AuthenticatedRouteHandler | null {
  const { request, env, url, pathname, method, correlationId, startTime, standardHeaders } = ctx;

  if (pathname === '/api/v1/status' && method === 'GET') {
    return async (deviceId) => {
      const status = await getStatus(env.DB, DEFAULT_USER_ID);
      console.log(
        JSON.stringify({
          correlationId,
          operation: 'status',
          deviceId,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );
      return jsonResponse(status, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/live' && method === 'GET') {
    return async (deviceId) => {
      const live = await getLiveStatus(env.DB, env.REPORTS_BUCKET, DEFAULT_USER_ID);
      const etag = buildLiveEtag(live);
      const liveHeaders = { ...standardHeaders, ETag: etag };

      if (matchesIfNoneMatch(request.headers.get('If-None-Match'), etag)) {
        console.log(
          JSON.stringify({
            correlationId,
            operation: 'live',
            deviceId,
            latencyMs: Date.now() - startTime,
            result: 'not_modified',
          })
        );
        return new Response(null, {
          status: 304,
          headers: liveHeaders,
        });
      }

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'live',
          deviceId,
          state: live.state,
          paceStatus: live.paceStatus,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );
      return jsonResponse(live, 200, liveHeaders);
    };
  }

  if (pathname === '/api/v1/live/stream' && method === 'GET') {
    return async (deviceId) => {
      console.log(
        JSON.stringify({
          correlationId,
          operation: 'live-stream',
          deviceId,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );
      return await createLiveStreamResponse(
        request,
        env,
        DEFAULT_USER_ID,
        standardHeaders
      );
    };
  }

  if (pathname === '/api/v1/clock-in' && method === 'POST') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const clockReq = validateClockRequest(rawBody);
      const result = await handleClockIn(env.DB, deviceId, clockReq);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'clock-in',
          deviceId,
          source: clockReq.source,
          changed: result.changed,
          latencyMs: Date.now() - startTime,
          result: result.changed ? 'changed' : 'no_change',
        })
      );

      return jsonResponse(result, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/clock-out' && method === 'POST') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const clockReq = validateClockRequest(rawBody);
      const result = await handleClockOut(env.DB, deviceId, clockReq);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'clock-out',
          deviceId,
          source: clockReq.source,
          changed: result.changed,
          latencyMs: Date.now() - startTime,
          result: result.changed ? 'changed' : 'no_change',
        })
      );

      return jsonResponse(result, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/shift/target' && method === 'PATCH') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const targetReq = validateUpdateTargetRequest(rawBody);
      const result = await handleUpdateTarget(env.DB, targetReq);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'update-shift-target',
          deviceId,
          targetClockOutUtc: result.targetClockOutUtc,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(result, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/undo' && method === 'POST') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const undoReq = validateUndoRequest(rawBody);
      const result = await handleUndo(env.DB, undoReq);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'undo',
          deviceId,
          undoneEventId: result.undoneEventId,
          restoredState: result.restoredState,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(result, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/events' && method === 'GET') {
    return async (deviceId) => {
      const events = await handleGetEvents(env.DB, DEFAULT_USER_ID, url);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'get-events',
          deviceId,
          count: events.length,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(events, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/reports/generate' && method === 'POST') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const reportReq = validateReportRequest(rawBody);
      const reportResult = await generateReport(
        env.DB,
        DEFAULT_USER_ID,
        reportReq,
        env.REPORTS_BUCKET
      );

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'generate-report',
          deviceId,
          format: reportReq.format ?? 'xlsx',
          preset: reportReq.preset,
          totalHours: reportResult.stats.totalHours,
          shiftsCount: reportResult.stats.totalShifts,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return new Response(reportResult.buffer, {
        status: 200,
        headers: {
          ...standardHeaders,
          'Content-Type': reportResult.contentType,
          'Content-Disposition': `attachment; filename="${reportResult.filename}"`,
          'X-Total-Hours': reportResult.stats.totalHours.toString(),
          'X-Total-Shifts': reportResult.stats.totalShifts.toString(),
        },
      });
    };
  }

  if (pathname === '/api/v1/reports/latest' && method === 'GET') {
    return async (deviceId) => {
      const latest = await getLatestReport(env.REPORTS_BUCKET);

      if (!latest) {
        throw new AppError(
          'NO_REPORTS_FOUND',
          'No automated reports have been generated yet.',
          404,
          correlationId
        );
      }

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'get-latest-report',
          deviceId,
          filename: latest.filename,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(latest, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/shift/switch-location' && method === 'POST') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const switchReq = validateSwitchLocationRequest(rawBody);
      const result = await handleSwitchLocation(env.DB, deviceId, switchReq);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'switch-location',
          deviceId,
          previousLocation: result.previousLocation,
          newLocation: result.newLocation,
          commuteMinutes: result.commuteMinutes,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(result, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/forecast/month' && method === 'POST') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const req = validateForecastRequest(rawBody);
      const forecast = await computeMonthForecast({
        db: env.DB,
        bucket: env.REPORTS_BUCKET,
        userId: DEFAULT_USER_ID,
        req,
      });

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'forecast-month',
          deviceId,
          month: req.month,
          strategy: req.strategy,
          isFeasible: forecast.summary.isFeasible,
          plannedNewDays: forecast.summary.plannedNewDays,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(forecast, 200, standardHeaders);
    };
  }

  if (pathname.startsWith('/api/v1/forecast/plan/') && method === 'GET') {
    return async (deviceId) => {
      const rawMonth = safeDecodePathSegment(
        pathname.slice('/api/v1/forecast/plan/'.length),
        correlationId
      );
      const month = validateMonthKey(rawMonth);
      const plan = await getMonthlyPlan(env.DB, DEFAULT_USER_ID, month);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'get-forecast-plan',
          deviceId,
          month,
          found: plan !== null,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(plan, 200, standardHeaders);
    };
  }

  if (pathname.startsWith('/api/v1/forecast/plan/') && method === 'PUT') {
    return async (deviceId) => {
      const rawMonth = safeDecodePathSegment(
        pathname.slice('/api/v1/forecast/plan/'.length),
        correlationId
      );
      const rawBody = await parseJsonBody(request, correlationId);
      const req = validateSavePlanRequest(rawMonth, rawBody);
      const forecast = await saveMonthlyPlan(
        env.DB,
        env.REPORTS_BUCKET,
        DEFAULT_USER_ID,
        req
      );

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'save-forecast-plan',
          deviceId,
          month: req.month,
          strategy: req.strategy,
          isFeasible: forecast.summary.isFeasible,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(forecast, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/forecast/widget' && method === 'GET') {
    return async (deviceId) => {
      const { payload, etag } = await getWidgetForecast({
        db: env.DB,
        bucket: env.REPORTS_BUCKET,
        userId: DEFAULT_USER_ID,
      });
      const widgetHeaders = { ...standardHeaders, ETag: etag };

      if (matchesIfNoneMatch(request.headers.get('If-None-Match'), etag)) {
        console.log(
          JSON.stringify({
            correlationId,
            operation: 'forecast-widget',
            deviceId,
            latencyMs: Date.now() - startTime,
            result: 'not_modified',
          })
        );
        return new Response(null, {
          status: 304,
          headers: widgetHeaders,
        });
      }

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'forecast-widget',
          deviceId,
          month: payload.month,
          state: payload.state,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(payload, 200, widgetHeaders);
    };
  }

  if (pathname === '/api/v1/reports/contract-profile' && method === 'GET') {
    return async (deviceId) => {
      const profile = await getContractProfileWithAssets(env.REPORTS_BUCKET);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'get-contract-profile',
          deviceId,
          monthlyHours: profile.monthlyHours ?? 80,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(profile, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/reports/contract-profile' && method === 'PUT') {
    return async (deviceId) => {
      const rawBody = await parseJsonBody(request, correlationId);
      const updated = await updateContractProfile(env.REPORTS_BUCKET, rawBody);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'put-contract-profile',
          deviceId,
          monthlyHours: updated.monthlyHours,
          regimesCount: updated.regimes?.length ?? 0,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(updated, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/reports/assets/signature' && method === 'GET') {
    return async (deviceId) => {
      if (!env.REPORTS_BUCKET) {
        throw new AppError(
          'STORAGE_NOT_CONFIGURED',
          'Cloud storage bucket is not configured on the server.',
          503,
          correlationId
        );
      }
      const object = await env.REPORTS_BUCKET.get(SIGNATURE_ASSET_KEY);
      if (!object) {
        throw new AppError('ASSET_NOT_FOUND', 'Signature image was not found.', 404, correlationId);
      }

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'get-signature-asset',
          deviceId,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return new Response(object.body, {
        status: 200,
        headers: {
          ...standardHeaders,
          'Content-Type': 'image/png',
          'Cache-Control': 'no-store',
        },
      });
    };
  }

  if (pathname === '/api/v1/reports/assets/signature' && method === 'PUT') {
    return async (deviceId) => {
      const bytes = await readBinaryUpload(request, MAX_SIGNATURE_BYTES, correlationId);
      const meta = await validateAndPutSignatureAsset(env.REPORTS_BUCKET, bytes);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'put-signature-asset',
          deviceId,
          sizeBytes: meta.sizeBytes,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(meta, 200, standardHeaders);
    };
  }

  if (pathname === '/api/v1/reports/assets/template' && method === 'GET') {
    return async (deviceId) => {
      if (!env.REPORTS_BUCKET) {
        throw new AppError(
          'STORAGE_NOT_CONFIGURED',
          'Cloud storage bucket is not configured on the server.',
          503,
          correlationId
        );
      }
      const object = await env.REPORTS_BUCKET.get(TEMPLATE_ASSET_KEY);
      if (!object) {
        throw new AppError('ASSET_NOT_FOUND', 'Template .docx file was not found.', 404, correlationId);
      }

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'get-template-asset',
          deviceId,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return new Response(object.body, {
        status: 200,
        headers: {
          ...standardHeaders,
          'Content-Type': DOCX_MIME_TYPE,
          'Content-Disposition': 'attachment; filename="umowa-zlecenie.docx"',
          'Cache-Control': 'no-store',
        },
      });
    };
  }

  if (pathname === '/api/v1/reports/assets/template' && method === 'PUT') {
    return async (deviceId) => {
      const bytes = await readBinaryUpload(request, MAX_TEMPLATE_BYTES, correlationId);
      const meta = await validateAndPutTemplateAsset(env.REPORTS_BUCKET, bytes);

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'put-template-asset',
          deviceId,
          sizeBytes: meta.sizeBytes,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return jsonResponse(meta, 200, standardHeaders);
    };
  }

  if (pathname.startsWith('/api/v1/reports/download/') && method === 'GET') {
    return async (deviceId) => {
      if (!env.REPORTS_BUCKET) {
        throw new AppError(
          'STORAGE_NOT_CONFIGURED',
          'Cloud storage bucket is not configured on the server.',
          503,
          correlationId
        );
      }

      const rawFilename = pathname.replace('/api/v1/reports/download/', '');
      const filename = safeDecodePathSegment(rawFilename, correlationId).trim();

      // Reject directory traversal or path separators
      if (filename.includes('/') || filename.includes('\\') || filename.includes('..')) {
        throw new AppError('INVALID_FILENAME', 'Invalid report filename requested.', 400, correlationId);
      }

      // Strict filename validation:
      // Matches work-hours-YYYY-MM-(formal|full).xlsx or work-hours-YYYY-MM-DD-to-YYYY-MM-DD-(formal|full).xlsx
      const SAFE_REPORT_FILENAME_REGEX =
        /^work-hours-(?:\d{4}-\d{2}|\d{4}-\d{2}-\d{2}-to-\d{4}-\d{2}-\d{2})-(?:formal|full)\.xlsx$/;
      if (!SAFE_REPORT_FILENAME_REGEX.test(filename)) {
        throw new AppError('INVALID_FILENAME', 'Invalid report filename requested.', 400, correlationId);
      }

      const key = `reports/${filename}`;
      const object = await env.REPORTS_BUCKET.get(key);

      if (!object) {
        throw new AppError('REPORT_NOT_FOUND', 'Requested report file was not found.', 404, correlationId);
      }

      console.log(
        JSON.stringify({
          correlationId,
          operation: 'download-report',
          deviceId,
          key,
          latencyMs: Date.now() - startTime,
          result: 'ok',
        })
      );

      return new Response(object.body, {
        status: 200,
        headers: {
          ...standardHeaders,
          'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          'Content-Disposition': `attachment; filename="${filename}"`,
        },
      });
    };
  }

  return null;
}

const ASSET_SECURITY_CSP = [
  "default-src 'self'",
  "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' https://www.gstatic.com",
  "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com",
  "font-src 'self' data: https://fonts.gstatic.com",
  "img-src 'self' data: blob:",
  "connect-src 'self' https://www.gstatic.com https://fonts.gstatic.com https://billable-api.kamilsuhak.workers.dev",
  "worker-src 'self' blob:",
  "object-src 'none'",
  "base-uri 'self'",
  "frame-ancestors 'none'",
  "form-action 'self'",
].join('; ');

function withAssetSecurityHeaders(response: Response): Response {
  const headers = new Headers(response.headers);
  headers.set('Content-Security-Policy', ASSET_SECURITY_CSP);
  headers.set('X-Frame-Options', 'DENY');
  headers.set('X-Content-Type-Options', 'nosniff');
  headers.set('Referrer-Policy', 'strict-origin-when-cross-origin');
  headers.set('Permissions-Policy', 'camera=(), microphone=(), geolocation=(), payment=()');

  return new Response(response.body, {
    status: response.status,
    statusText: response.statusText,
    headers,
  });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const startTime = Date.now();
    const correlationId = getCorrelationId(request);
    const url = new URL(request.url);
    const pathname = url.pathname;
    const method = request.method.toUpperCase();

    // Serve static frontend assets for non-API routes when ASSETS binding is available
    if (!pathname.startsWith('/api/') && env.ASSETS) {
      const assetResponse = await env.ASSETS.fetch(request);
      return withAssetSecurityHeaders(assetResponse);
    }

    const allowedOrigin = getAllowedOrigin(request, env);

    const standardHeaders: Record<string, string> = {
      'X-Correlation-ID': correlationId,
      'X-Content-Type-Options': 'nosniff',
      'Referrer-Policy': 'strict-origin-when-cross-origin',
      'Vary': 'Origin',
      'Cache-Control': 'no-store, no-cache, must-revalidate',
      'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, OPTIONS',
      'Access-Control-Allow-Headers': 'Authorization, Content-Type, X-Correlation-ID, If-None-Match',
      'Access-Control-Expose-Headers':
        'Content-Disposition, X-Total-Hours, X-Total-Shifts, X-Correlation-ID, ETag',
    };

    if (allowedOrigin) {
      standardHeaders['Access-Control-Allow-Origin'] = allowedOrigin;
    }

    if (method === 'OPTIONS') {
      return new Response(null, {
        status: 204,
        headers: standardHeaders,
      });
    }

    try {
      const { deviceId } = await authenticateDevice(request, env);

      const routeHandler = matchAuthenticatedApiRoute({
        request,
        env,
        url,
        pathname,
        method,
        correlationId,
        startTime,
        standardHeaders,
      });

      if (!routeHandler) {
        return errorResponse('NOT_FOUND', 'The requested resource was not found.', 404, correlationId, standardHeaders);
      }

      const autoStopped = await materializeAutoClockOutIfDue(env.DB, DEFAULT_USER_ID);
      if (autoStopped) {
        console.log(
          JSON.stringify({
            correlationId,
            operation: 'auto-clock-out',
            deviceId,
            userId: DEFAULT_USER_ID,
          })
        );
      }

      return await routeHandler(deviceId);
    } catch (err: unknown) {
      const latencyMs = Date.now() - startTime;
      if (err instanceof AppError) {
        console.warn(
          JSON.stringify({
            correlationId,
            pathname,
            method,
            code: err.code,
            status: err.status,
            latencyMs,
          })
        );
        return errorResponse(err.code, err.message, err.status, err.requestId ?? correlationId, standardHeaders);
      }

      console.error(
        JSON.stringify({
          correlationId,
          pathname,
          method,
          latencyMs,
          error: 'Unhandled server error',
        })
      );
      return errorResponse('INTERNAL_ERROR', 'An unexpected error occurred.', 500, correlationId, standardHeaders);
    }
  },

  async scheduled(
    event: { cron: string; scheduledTime: number },
    env: Env,
    ctx: { waitUntil: (promise: Promise<unknown>) => void }
  ): Promise<void> {
    ctx.waitUntil(
      materializeAutoClockOutIfDue(env.DB, DEFAULT_USER_ID)
        .then((autoStopped) => {
          if (autoStopped) {
            console.log(
              JSON.stringify({
                operation: 'auto-clock-out',
                trigger: 'scheduled',
                cron: event.cron,
                scheduledTime: event.scheduledTime,
                userId: DEFAULT_USER_ID,
              })
            );
          }
          return runScheduledMonthlyReport(env.DB, env.REPORTS_BUCKET);
        })
        .then((res) => {
          console.log(
            JSON.stringify({
              operation: 'scheduled-monthly-report',
              cron: event.cron,
              scheduledTime: event.scheduledTime,
              result: res ? 'ok' : 'skipped',
            })
          );
        })
        .catch((err) => {
          console.error(
            JSON.stringify({
              operation: 'scheduled-monthly-report',
              error: err instanceof Error ? err.message : String(err),
            })
          );
        })
    );
  },
};
