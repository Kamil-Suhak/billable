import type { D1Database, R2Bucket } from '@cloudflare/workers-types';
import type {
  ContractAssetMeta,
  ContractAssetsInfo,
  ContractProfile,
  ContractProfileResponse,
  ContractRegime,
  EventRow,
  GenerateReportRequestBody,
  PlannedShiftItem,
  ReportFormat,
  ReportMetadata,
  ReportPreset,
  ReportStats,
  ShiftSummaryItem,
} from '../types';
import { isValidYmd, materializeProfileForDate, resolveRegimeForDate } from './contract_types';
import { AppError } from '../errors';
import { DEFAULT_USER_ID } from '../clock';
import {
  formatDuration,
  getCurrentWarsawMonthRangeUtc,
  getPreviousWarsawMonthRangeUtc,
  getWarsawDateComponents,
  getWarsawMonthRangeUtc,
  warsawDateRangeToUtc,
} from '../status';
import { formatWarsawDate, generateExcelWorkbook } from './excel_generator';
import { aggregateDailyContractHours, generateContractDocx, unzipBuffer } from './docx_generator';

export const EXCEL_MIME_TYPE =
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
export const DOCX_MIME_TYPE =
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

export function validateReportRequest(
  body: unknown,
  now: Date = new Date()
): GenerateReportRequestBody {
  if (!body || typeof body !== 'object') {
    throw new AppError('VALIDATION_ERROR', 'Request body must be a JSON object.', 400);
  }

  const {
    format: rawFormat,
    startDate,
    endDate,
    preset,
    options,
    plannedShifts: rawPlannedShifts,
  } = body as Record<string, unknown>;

  const format: ReportFormat = rawFormat === 'docx' ? 'docx' : 'xlsx';

  let validatedPlannedShifts: PlannedShiftItem[] | undefined;
  if (rawPlannedShifts !== undefined) {
    if (!Array.isArray(rawPlannedShifts)) {
      throw new AppError('VALIDATION_ERROR', 'plannedShifts must be an array.', 400);
    }
    validatedPlannedShifts = [];
    for (const item of rawPlannedShifts) {
      if (!item || typeof item !== 'object') {
        throw new AppError('VALIDATION_ERROR', 'Each plannedShift must be an object.', 400);
      }
      const { date, durationMinutes } = item as Record<string, unknown>;
      if (typeof date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(date.trim())) {
        throw new AppError(
          'VALIDATION_ERROR',
          'Each plannedShift date must be in YYYY-MM-DD format.',
          400
        );
      }
      if (
        typeof durationMinutes !== 'number' ||
        !Number.isInteger(durationMinutes) ||
        durationMinutes < 0 ||
        durationMinutes > 1440
      ) {
        throw new AppError(
          'VALIDATION_ERROR',
          'Each plannedShift durationMinutes must be an integer between 0 and 1440.',
          400
        );
      }
      if (durationMinutes > 0) {
        validatedPlannedShifts.push({
          date: date.trim(),
          durationMinutes,
        });
      }
    }
  }

  // Formal .docx reports use the specified month (or default to current Warsaw calendar month)
  if (format === 'docx') {
    let monthRange: { startIso: string; endIso: string; monthString: string };
    if (startDate !== undefined && startDate !== null) {
      if (typeof startDate !== 'string') {
        throw new AppError(
          'VALIDATION_ERROR',
          'startDate must be a string starting with YYYY-MM.',
          400
        );
      }
      const trimmed = startDate.trim();
      if (trimmed.length > 0) {
        const match = trimmed.match(/^(\d{4})-(\d{2})(?:-\d{2}(?:T.*)?)?$/);
        if (!match) {
          throw new AppError(
            'VALIDATION_ERROR',
            'startDate must be in YYYY-MM or YYYY-MM-DD format for formal .docx reports.',
            400
          );
        }
        const year = parseInt(match[1], 10);
        const month = parseInt(match[2], 10);
        if (month < 1 || month > 12) {
          throw new AppError(
            'VALIDATION_ERROR',
            'startDate month must be between 01 and 12.',
            400
          );
        }
        monthRange = getWarsawMonthRangeUtc(year, month);
      } else {
        monthRange = getCurrentWarsawMonthRangeUtc(now);
      }
    } else {
      monthRange = getCurrentWarsawMonthRangeUtc(now);
    }

    return {
      format: 'docx',
      startDate: monthRange.startIso,
      endDate: monthRange.endIso,
      preset: 'formal',
      ...(validatedPlannedShifts ? { plannedShifts: validatedPlannedShifts } : {}),
    };
  }

  if (typeof startDate !== 'string' || !startDate.trim()) {
    throw new AppError('VALIDATION_ERROR', 'startDate is required.', 400);
  }

  if (typeof endDate !== 'string' || !endDate.trim()) {
    throw new AppError('VALIDATION_ERROR', 'endDate is required.', 400);
  }

  const startParsed = new Date(startDate.includes('T') ? startDate : `${startDate}T00:00:00.000Z`);
  const endParsed = new Date(endDate.includes('T') ? endDate : `${endDate}T23:59:59.999Z`);

  if (isNaN(startParsed.getTime()) || isNaN(endParsed.getTime())) {
    throw new AppError('VALIDATION_ERROR', 'startDate and endDate must be valid dates.', 400);
  }

  if (endParsed.getTime() < startParsed.getTime()) {
    throw new AppError('INVALID_DATE_RANGE', 'endDate must be on or after startDate.', 400);
  }

  const validPreset: ReportPreset = preset === 'formal' ? 'formal' : 'full';

  const validatedOptions =
    options && typeof options === 'object'
      ? {
          includeStats: Boolean((options as Record<string, unknown>).includeStats),
          includeSource: Boolean((options as Record<string, unknown>).includeSource),
        }
      : {
          includeStats: true,
          includeSource: true,
        };

  return {
    format: 'xlsx',
    startDate: startParsed.toISOString(),
    endDate: endParsed.toISOString(),
    preset: validPreset,
    options: validatedOptions,
  };
}

export async function fetchEventsForRange(
  db: D1Database,
  userId: string,
  startIso: string,
  endIso: string,
  inclusiveEnd = true
): Promise<EventRow[]> {
  const query = inclusiveEnd
    ? `SELECT * FROM events
       WHERE user_id = ? AND occurred_at_utc >= ? AND occurred_at_utc <= ?
       ORDER BY occurred_at_utc ASC, created_at_utc ASC, rowid ASC`
    : `SELECT * FROM events
       WHERE user_id = ? AND occurred_at_utc >= ? AND occurred_at_utc < ?
       ORDER BY occurred_at_utc ASC, created_at_utc ASC, rowid ASC`;

  const { results } = await db
    .prepare(query)
    .bind(userId, startIso, endIso)
    .all<EventRow>();

  return results ?? [];
}

export async function generateReport(
  db: D1Database,
  userId: string,
  request: GenerateReportRequestBody,
  bucket?: R2Bucket,
  now: Date = new Date()
): Promise<{
  buffer: Uint8Array;
  filename: string;
  contentType: string;
  shifts: ShiftSummaryItem[];
  stats: ReportStats;
}> {
  if (request.format === 'docx') {
    if (!bucket) {
      throw new AppError(
        'STORAGE_NOT_CONFIGURED',
        'Cloud storage bucket is required to load formal .docx templates.',
        503
      );
    }

    const [templateObj, profileObj, signatureObj] = await Promise.all([
      bucket.get('templates/umowa-zlecenie.docx'),
      bucket.get('templates/contract-profile.json'),
      bucket.get('templates/signature.png'),
    ]);

    if (!templateObj) {
      throw new AppError(
        'TEMPLATE_NOT_FOUND',
        'Missing templates/umowa-zlecenie.docx in R2 bucket.',
        404
      );
    }
    if (!profileObj) {
      throw new AppError(
        'TEMPLATE_NOT_FOUND',
        'Missing templates/contract-profile.json in R2 bucket.',
        404
      );
    }
    if (!signatureObj) {
      throw new AppError(
        'TEMPLATE_NOT_FOUND',
        'Missing templates/signature.png in R2 bucket.',
        404
      );
    }

    const [templateBuf, profileText, signatureBuf] = await Promise.all([
      templateObj.arrayBuffer(),
      profileObj.text(),
      signatureObj.arrayBuffer(),
    ]);

    let profile: ContractProfile;
    try {
      profile = JSON.parse(profileText) as ContractProfile;
    } catch {
      throw new AppError(
        'INVALID_TEMPLATE_PROFILE',
        'templates/contract-profile.json is not valid JSON.',
        500
      );
    }

    const startIso = request.startDate;
    const endIso = request.endDate;
    const monthString = formatWarsawDate(new Date(startIso)).slice(0, 7);
    // Include +24h query tail so a shift starting on the last day of the month and ending after midnight pairs with its clock_out
    const queryEndIso = new Date(new Date(endIso).getTime() + 24 * 60 * 60 * 1000).toISOString();
    const events = await fetchEventsForRange(db, userId, startIso, queryEndIso, false);

    const effectiveProfile = materializeProfileForDate(profile, monthString);
    const targetMonthlyHours = effectiveProfile.monthlyHours ?? 80;
    const requiredTotalMinutes = targetMonthlyHours * 60;

    const dailyRows = aggregateDailyContractHours(
      events,
      request.plannedShifts ?? [],
      monthString,
      targetMonthlyHours
    );

    const totalMinutes = dailyRows.reduce((acc, r) => acc + r.durationMinutes, 0);
    if (totalMinutes !== requiredTotalMinutes) {
      throw new AppError(
        'VALIDATION_ERROR',
        `Formal contract report requires total worked + planned time to equal exactly ${targetMonthlyHours} hours (${requiredTotalMinutes} minutes). Current total: ${formatDuration(totalMinutes * 60)} (${totalMinutes} minutes).`,
        400
      );
    }

    const issueYear = parseInt(monthString.slice(0, 4), 10);
    const issueMonth = parseInt(monthString.slice(5, 7), 10);
    const daysInMonth = new Date(Date.UTC(issueYear, issueMonth, 0)).getUTCDate();
    const signingDay = String(Math.min(30, daysInMonth)).padStart(2, '0');
    const issueDateWarsaw = `${monthString}-${signingDay}`;
    const docxBuffer = await generateContractDocx({
      templateDocxBytes: new Uint8Array(templateBuf),
      signaturePngBytes: new Uint8Array(signatureBuf),
      profile: effectiveProfile,
      dailyRows,
      issueDateWarsaw,
    });

    const totalHours = Math.round((totalMinutes / 60) * 100) / 100;
    const avgMinutes = dailyRows.length > 0 ? Math.round(totalMinutes / dailyRows.length) : 0;
    const longestMinutes =
      dailyRows.length > 0 ? Math.max(...dailyRows.map((r) => r.durationMinutes)) : 0;

    return {
      buffer: docxBuffer,
      filename: `zalaczniki-umowa-zlecenie-${monthString}.docx`,
      contentType: DOCX_MIME_TYPE,
      shifts: [],
      stats: {
        totalHours,
        totalHoursFormatted: formatDuration(totalMinutes * 60),
        totalShifts: dailyRows.length,
        totalDays: dailyRows.length,
        averageShiftMinutes: avgMinutes,
        averageShiftFormatted: formatDuration(avgMinutes * 60),
        longestShiftMinutes: longestMinutes,
        longestShiftFormatted: formatDuration(longestMinutes * 60),
      },
    };
  }

  const startDay = request.startDate.slice(0, 10);
  const endDay = request.endDate.slice(0, 10);
  const { startIso: warsawStartIso, endIso: warsawEndIso } = warsawDateRangeToUtc(startDay, endDay);
  const queryEndIso = new Date(new Date(warsawEndIso).getTime() + 24 * 60 * 60 * 1000).toISOString();

  const rawEvents = await fetchEventsForRange(db, userId, warsawStartIso, queryEndIso, false);
  const result = generateExcelWorkbook(
    rawEvents,
    {
      ...request,
      preset: 'full',
      options: { includeStats: true, includeSource: true },
    },
    { startDay, endDay }
  );

  const filename = `work-hours-${startDay}-to-${endDay}-full.xlsx`;

  return {
    buffer: result.buffer,
    filename,
    contentType: EXCEL_MIME_TYPE,
    shifts: result.shifts,
    stats: result.stats,
  };
}

export async function saveReportToR2(
  bucket: R2Bucket,
  filename: string,
  buffer: Uint8Array,
  customMetadata: Record<string, string> = {}
): Promise<void> {
  await bucket.put(filename, buffer, {
    httpMetadata: {
      contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      contentDisposition: `attachment; filename="${filename.split('/').pop()}"`,
    },
    customMetadata,
  });
}

export async function getLatestReport(
  bucket?: R2Bucket
): Promise<ReportMetadata | null> {
  if (!bucket) {
    return null;
  }

  // 1. Try reading metadata index pointer
  const indexObj = await bucket.get('reports/latest.json');
  if (indexObj) {
    const text = await indexObj.text();
    try {
      return JSON.parse(text) as ReportMetadata;
    } catch (_) {}
  }

  // 2. Fallback: paginate through all objects under reports/ and pick newest .xlsx
  let cursor: string | undefined;
  let newest: Awaited<ReturnType<R2Bucket['list']>>['objects'][number] | null = null;

  do {
    const listing = await bucket.list({ prefix: 'reports/', limit: 1000, cursor });
    for (const obj of listing.objects) {
      if (!obj.key.endsWith('.xlsx')) continue;
      if (!newest || obj.uploaded.getTime() > newest.uploaded.getTime()) {
        newest = obj;
      }
    }
    if (!listing.truncated || !listing.cursor || listing.cursor === cursor) {
      break;
    }
    cursor = listing.cursor;
  } while (true);

  if (!newest) {
    return null;
  }

  const filename = newest.key;
  const monthMatch = filename.match(/\d{4}-\d{2}/);

  return {
    filename,
    sizeBytes: newest.size,
    uploadedAtUtc: newest.uploaded.toISOString(),
    preset: filename.includes('formal') ? 'formal' : 'full',
    month: monthMatch ? monthMatch[0] : 'Unknown',
  };
}

export async function runScheduledMonthlyReport(
  db: D1Database,
  bucket?: R2Bucket,
  now: Date = new Date()
): Promise<{ fullFilename: string } | null> {
  // Determine previous calendar month range in Europe/Warsaw
  const { startIso, endIso, monthString: monthStr } = getPreviousWarsawMonthRangeUtc(now);
  const queryEndIso = new Date(new Date(endIso).getTime() + 24 * 60 * 60 * 1000).toISOString();

  const events = await fetchEventsForRange(
    db,
    DEFAULT_USER_ID,
    startIso,
    queryEndIso,
    false
  );

  // Generate comprehensive Full Excel report with all fields and summary statistics
  const full = generateExcelWorkbook(
    events,
    {
      startDate: startIso,
      endDate: endIso,
      preset: 'full',
      options: { includeStats: true, includeSource: true },
    },
    { monthString: monthStr }
  );

  const fullFilename = `reports/work-hours-${monthStr}-full.xlsx`;

  if (bucket) {
    await saveReportToR2(bucket, fullFilename, full.buffer, {
      preset: 'full',
      month: monthStr,
      shifts: String(full.shifts.length),
      totalHours: String(full.stats.totalHours),
    });

    // Update latest.json metadata pointer
    const latestMeta: ReportMetadata = {
      filename: fullFilename,
      sizeBytes: full.buffer.length,
      uploadedAtUtc: new Date().toISOString(),
      preset: 'full',
      month: monthStr,
    };

    await bucket.put('reports/latest.json', JSON.stringify(latestMeta), {
      httpMetadata: { contentType: 'application/json' },
    });
  }

  return { fullFilename };
}

export async function getContractProfile(
  bucket?: R2Bucket
): Promise<ContractProfile | null> {
  if (!bucket) return null;
  const obj = await bucket.get('templates/contract-profile.json');
  if (!obj) return null;
  try {
    const text = await obj.text();
    return JSON.parse(text) as ContractProfile;
  } catch {
    return null;
  }
}

export const SIGNATURE_ASSET_KEY = 'templates/signature.png';
export const TEMPLATE_ASSET_KEY = 'templates/umowa-zlecenie.docx';
export const PROFILE_ASSET_KEY = 'templates/contract-profile.json';

export const MAX_SIGNATURE_BYTES = 2 * 1024 * 1024; // 2 MB
export const MAX_TEMPLATE_BYTES = 5 * 1024 * 1024;  // 5 MB

const PNG_MAGIC = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const ZIP_MAGIC = [0x50, 0x4b, 0x03, 0x04];

export function hasPngMagicBytes(bytes: Uint8Array): boolean {
  if (bytes.length < PNG_MAGIC.length) return false;
  for (let i = 0; i < PNG_MAGIC.length; i++) {
    if (bytes[i] !== PNG_MAGIC[i]) return false;
  }
  return true;
}

export function hasZipMagicBytes(bytes: Uint8Array): boolean {
  if (bytes.length < ZIP_MAGIC.length) return false;
  for (let i = 0; i < ZIP_MAGIC.length; i++) {
    if (bytes[i] !== ZIP_MAGIC[i]) return false;
  }
  return true;
}

async function headAssetMeta(
  bucket: R2Bucket,
  key: string
): Promise<ContractAssetMeta> {
  try {
    if (typeof bucket.head === 'function') {
      const info = await bucket.head(key);
      if (!info) return { exists: false };
      return {
        exists: true,
        sizeBytes: info.size,
        uploadedAtUtc: info.uploaded.toISOString(),
      };
    }
    const obj = await bucket.get(key);
    if (!obj) return { exists: false };
    return {
      exists: true,
      sizeBytes: obj.size,
      uploadedAtUtc: obj.uploaded?.toISOString?.(),
    };
  } catch {
    return { exists: false };
  }
}

export async function getContractProfileWithAssets(
  bucket?: R2Bucket
): Promise<ContractProfileResponse> {
  if (!bucket) {
    return {
      contractorName: '',
      contractDate: '',
      hourlyRatePln: 0,
      monthlyHours: 80,
      assets: {
        signature: { exists: false },
        template: { exists: false },
      },
    };
  }

  const [profile, sigMeta, tplMeta] = await Promise.all([
    getContractProfile(bucket),
    headAssetMeta(bucket, SIGNATURE_ASSET_KEY),
    headAssetMeta(bucket, TEMPLATE_ASSET_KEY),
  ]);

  const assets: ContractAssetsInfo = {
    signature: sigMeta,
    template: tplMeta,
  };

  if (!profile) {
    return {
      contractorName: '',
      contractDate: '',
      hourlyRatePln: 0,
      monthlyHours: 80,
      assets,
    };
  }

  return {
    ...profile,
    assets,
  };
}

export function validateContractProfileInput(
  body: unknown,
  now: Date = new Date()
): ContractProfile {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new AppError('VALIDATION_ERROR', 'Contract profile must be a JSON object.', 400);
  }
  const rec = body as Record<string, unknown>;

  const contractorName =
    typeof rec.contractorName === 'string' ? rec.contractorName.trim() : '';
  const contractDate =
    typeof rec.contractDate === 'string' ? rec.contractDate.trim() : '';
  const issuePlace =
    typeof rec.issuePlace === 'string' && rec.issuePlace.trim().length > 0
      ? rec.issuePlace.trim()
      : 'Mielec';

  const monthlyHours = rec.monthlyHours;
  if (
    typeof monthlyHours !== 'number' ||
    !Number.isFinite(monthlyHours) ||
    monthlyHours < 1 ||
    monthlyHours > 300
  ) {
    throw new AppError(
      'VALIDATION_ERROR',
      'monthlyHours must be a number between 1 and 300.',
      400
    );
  }

  const hourlyRatePln = rec.hourlyRatePln;
  if (
    typeof hourlyRatePln !== 'number' ||
    !Number.isFinite(hourlyRatePln) ||
    hourlyRatePln <= 0
  ) {
    throw new AppError(
      'VALIDATION_ERROR',
      'hourlyRatePln must be a positive number.',
      400
    );
  }

  let grossAmountPln: number | undefined;
  if (rec.grossAmountPln !== undefined && rec.grossAmountPln !== null) {
    if (
      typeof rec.grossAmountPln !== 'number' ||
      !Number.isFinite(rec.grossAmountPln) ||
      rec.grossAmountPln < 0
    ) {
      throw new AppError(
        'VALIDATION_ERROR',
        'grossAmountPln must be a non-negative number.',
        400
      );
    }
    grossAmountPln = Math.round(rec.grossAmountPln * 100) / 100;
  }

  let regimes: ContractRegime[] | undefined;
  if (rec.regimes !== undefined && rec.regimes !== null) {
    if (!Array.isArray(rec.regimes)) {
      throw new AppError('VALIDATION_ERROR', 'regimes must be an array.', 400);
    }
    const seenDates = new Set<string>();
    regimes = [];
    for (let i = 0; i < rec.regimes.length; i++) {
      const item = rec.regimes[i];
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        throw new AppError('VALIDATION_ERROR', `regimes[${i}] must be an object.`, 400);
      }
      const r = item as Record<string, unknown>;
      const effectiveFrom =
        typeof r.effectiveFrom === 'string' ? r.effectiveFrom.trim() : '';
      if (!isValidYmd(effectiveFrom)) {
        throw new AppError(
          'VALIDATION_ERROR',
          `regimes[${i}].effectiveFrom must be a valid YYYY-MM-DD date.`,
          400
        );
      }
      if (seenDates.has(effectiveFrom)) {
        throw new AppError(
          'VALIDATION_ERROR',
          `Duplicate regime effectiveFrom date: "${effectiveFrom}".`,
          400
        );
      }
      seenDates.add(effectiveFrom);

      if (
        typeof r.monthlyHours !== 'number' ||
        !Number.isFinite(r.monthlyHours) ||
        r.monthlyHours < 1 ||
        r.monthlyHours > 300
      ) {
        throw new AppError(
          'VALIDATION_ERROR',
          `regimes[${i}].monthlyHours must be between 1 and 300.`,
          400
        );
      }

      if (
        typeof r.hourlyRatePln !== 'number' ||
        !Number.isFinite(r.hourlyRatePln) ||
        r.hourlyRatePln <= 0
      ) {
        throw new AppError(
          'VALIDATION_ERROR',
          `regimes[${i}].hourlyRatePln must be a positive number.`,
          400
        );
      }

      const id =
        typeof r.id === 'string' && r.id.trim().length > 0
          ? r.id.trim()
          : `regime-${effectiveFrom.slice(0, 7)}`;

      let rGross: number | undefined;
      if (r.grossAmountPln !== undefined && r.grossAmountPln !== null) {
        if (
          typeof r.grossAmountPln !== 'number' ||
          !Number.isFinite(r.grossAmountPln) ||
          r.grossAmountPln < 0
        ) {
          throw new AppError(
            'VALIDATION_ERROR',
            `regimes[${i}].grossAmountPln must be a non-negative number.`,
            400
          );
        }
        rGross = Math.round(r.grossAmountPln * 100) / 100;
      }

      const rContractDate =
        typeof r.contractDate === 'string' && r.contractDate.trim().length > 0
          ? r.contractDate.trim()
          : undefined;
      const rLabel =
        typeof r.label === 'string' && r.label.trim().length > 0
          ? r.label.trim()
          : undefined;

      regimes.push({
        id,
        effectiveFrom,
        monthlyHours: r.monthlyHours,
        hourlyRatePln: r.hourlyRatePln,
        ...(rGross !== undefined ? { grossAmountPln: rGross } : {}),
        ...(rContractDate ? { contractDate: rContractDate } : {}),
        ...(rLabel ? { label: rLabel } : {}),
      });
    }

    regimes.sort((a, b) => a.effectiveFrom.localeCompare(b.effectiveFrom));
  }

  const baseProfile: ContractProfile = {
    contractorName,
    contractDate,
    hourlyRatePln,
    monthlyHours,
    ...(grossAmountPln !== undefined ? { grossAmountPln } : {}),
    issuePlace,
    ...(regimes && regimes.length > 0 ? { regimes } : {}),
  };

  // Sync top-level scalar fields to the currently active regime (for legacy readers)
  if (regimes && regimes.length > 0) {
    const todayWarsaw = getWarsawDateComponents(now).dateString;
    const active = resolveRegimeForDate(baseProfile, todayWarsaw);
    baseProfile.monthlyHours = active.monthlyHours;
    baseProfile.hourlyRatePln = active.hourlyRatePln;
    baseProfile.grossAmountPln =
      active.grossAmountPln ??
      Math.round(active.monthlyHours * active.hourlyRatePln * 100) / 100;
    if (active.contractDate) {
      baseProfile.contractDate = active.contractDate;
    }
  }

  return baseProfile;
}

export async function updateContractProfile(
  bucket: R2Bucket | undefined,
  rawBody: unknown,
  now: Date = new Date()
): Promise<ContractProfileResponse> {
  if (!bucket) {
    throw new AppError(
      'STORAGE_NOT_CONFIGURED',
      'Cloud storage bucket is not configured on the server.',
      503
    );
  }
  const validated = validateContractProfileInput(rawBody, now);
  await bucket.put(PROFILE_ASSET_KEY, JSON.stringify(validated, null, 2), {
    httpMetadata: { contentType: 'application/json' },
  });
  return getContractProfileWithAssets(bucket);
}

export async function validateAndPutSignatureAsset(
  bucket: R2Bucket | undefined,
  bytes: Uint8Array
): Promise<ContractAssetMeta> {
  if (!bucket) {
    throw new AppError(
      'STORAGE_NOT_CONFIGURED',
      'Cloud storage bucket is not configured on the server.',
      503
    );
  }
  if (bytes.byteLength === 0) {
    throw new AppError('VALIDATION_ERROR', 'Signature file cannot be empty.', 400);
  }
  if (bytes.byteLength > MAX_SIGNATURE_BYTES) {
    throw new AppError(
      'PAYLOAD_TOO_LARGE',
      'Signature PNG exceeds maximum size of 2 MB.',
      413
    );
  }
  if (!hasPngMagicBytes(bytes)) {
    throw new AppError(
      'INVALID_FILE_FORMAT',
      'Uploaded signature must be a valid PNG image.',
      400
    );
  }
  await bucket.put(SIGNATURE_ASSET_KEY, bytes, {
    httpMetadata: { contentType: 'image/png', cacheControl: 'no-store' },
  });
  return {
    exists: true,
    sizeBytes: bytes.byteLength,
    uploadedAtUtc: new Date().toISOString(),
  };
}

export async function validateAndPutTemplateAsset(
  bucket: R2Bucket | undefined,
  bytes: Uint8Array
): Promise<ContractAssetMeta> {
  if (!bucket) {
    throw new AppError(
      'STORAGE_NOT_CONFIGURED',
      'Cloud storage bucket is not configured on the server.',
      503
    );
  }
  if (bytes.byteLength === 0) {
    throw new AppError('VALIDATION_ERROR', 'Template file cannot be empty.', 400);
  }
  if (bytes.byteLength > MAX_TEMPLATE_BYTES) {
    throw new AppError(
      'PAYLOAD_TOO_LARGE',
      'Template DOCX exceeds maximum size of 5 MB.',
      413
    );
  }
  if (!hasZipMagicBytes(bytes)) {
    throw new AppError(
      'INVALID_FILE_FORMAT',
      'Uploaded template must be a valid .docx (ZIP) archive.',
      400
    );
  }

  let hasDocumentXml = false;
  try {
    const entries = await unzipBuffer(bytes);
    hasDocumentXml = entries.some((entry) => entry.path === 'word/document.xml');
  } catch {
    throw new AppError(
      'INVALID_FILE_FORMAT',
      'Uploaded template archive could not be parsed as a valid .docx file.',
      400
    );
  }

  if (!hasDocumentXml) {
    throw new AppError(
      'INVALID_FILE_FORMAT',
      'Uploaded .docx archive is missing word/document.xml.',
      400
    );
  }

  await bucket.put(TEMPLATE_ASSET_KEY, bytes, {
    httpMetadata: { contentType: DOCX_MIME_TYPE },
  });
  return {
    exists: true,
    sizeBytes: bytes.byteLength,
    uploadedAtUtc: new Date().toISOString(),
  };
}

