export type WorkState = 'clocked_in' | 'clocked_out';

export type EventSource =
  | 'flutter_app'
  | 'android_widget'
  | 'admin_manual'
  | 'web_dashboard'
  | 'desktop_widget'
  | 'cli';

export type EventType = 'clock_in' | 'clock_out';

export type WorkLocation = 'remote' | 'in-office';

export interface Env {
  DB: D1Database;
  DEVICE_TOKEN_PEPPER?: string;
  REPORTS_BUCKET?: R2Bucket;
  ASSETS?: Fetcher;
  ALLOWED_ORIGINS?: string;
  ALLOW_LOCALHOST_CORS?: string;
}

export interface DeviceRow {
  id: string;
  name: string;
  token_hash: string;
  enabled: number;
  created_at_utc: string;
}

export interface WorkStateRow {
  user_id: string;
  state: WorkState;
  active_since_utc: string | null;
  target_clock_out_utc: string | null;
  version: number;
  updated_at_utc: string;
}

export interface EventRow {
  id: string;
  request_id: string;
  user_id: string;
  device_id: string | null;
  event_type: EventType;
  source: EventSource;
  occurred_at_utc: string;
  created_at_utc: string;
  reason: string | null;
  location?: WorkLocation;
}

export interface ProcessedRequestRow {
  request_id: string;
  user_id: string;
  operation: string;
  response_json: string;
  created_at_utc: string;
}

export interface ClockRequestBody {
  requestId: string;
  source: EventSource;
  offsetMinutes?: number;
  location?: WorkLocation;
  targetMinutes?: number;
}

export interface LatestEventInfo {
  id: string;
  eventType: EventType;
  occurredAtUtc: string;
  createdAtUtc?: string;
  location?: WorkLocation;
}

export type PaceStatus = 'idle' | 'on_track' | 'near_target' | 'overtime';

export interface CommandResponse {
  state: WorkState;
  changed: boolean;
  activeSince: string | null;
  targetClockOutUtc: string | null;
  serverTime: string;
  todaySeconds: number;
  monthSeconds: number;
  latestEvent?: LatestEventInfo | null;
}

export interface StatusResponse {
  state: WorkState;
  activeLocation: WorkLocation | null;
  activeSince: string | null;
  targetClockOutUtc: string | null;
  serverTime: string;
  todaySeconds: number;
  monthSeconds: number;
  latestEvent?: LatestEventInfo | null;
}

export interface LiveStatusResponse {
  state: WorkState;
  activeLocation: WorkLocation | null;
  activeSince: string | null;
  targetClockOutUtc: string | null;
  serverTime: string;
  version: number;
  elapsedSeconds: number;
  remainingTargetSeconds: number | null;
  targetProgress: number | null;
  todaySeconds: number;
  monthSeconds: number;
  monthlyGoalHours: number;
  monthProgress: number;
  paceStatus: PaceStatus;
  latestEvent: LatestEventInfo | null;
}

export type UpdateTargetRequestBody =
  | { deltaMinutes: number }
  | { targetMinutes: number | null };

export interface UndoRequestBody {
  requestId: string;
  eventId: string;
}

export interface UndoResponse {
  success: boolean;
  undoneEventId: string;
  restoredState: WorkState;
  activeSince: string | null;
  targetClockOutUtc: string | null;
  serverTime: string;
  todaySeconds: number;
  monthSeconds: number;
  latestEvent?: LatestEventInfo | null;
}

export interface ApiErrorResponse {
  error: {
    code: string;
    message: string;
    requestId?: string;
  };
}

export type ReportPreset = 'formal' | 'full';

export type ReportFormat = 'xlsx' | 'docx';

export interface PlannedShiftItem {
  date: string;
  durationMinutes: number;
}

export type {
  ContractAssetMeta,
  ContractAssetsInfo,
  ContractProfile,
  ContractProfileResponse,
  ContractRegime,
} from './reports/contract_types';

export interface SwitchLocationRequestBody {
  requestId: string;
  source: EventSource;
  newLocation: WorkLocation;
  commuteMinutes?: number;
}

export interface SwitchLocationResponse extends CommandResponse {
  previousLocation: WorkLocation;
  newLocation: WorkLocation;
  commuteMinutes: number;
  clockOutAtUtc: string;
  newClockInAtUtc: string;
}

export interface MonthlyPlanRow {
  user_id: string;
  month_key: string;
  strategy: 'habit' | 'frontload' | 'compact';
  rounding_minutes: 30 | 60;
  excluded_dates_json: string;
  pinned_shifts_json: string;
  baseline_plan_json: string;
  submitted_at_utc: string | null;
  updated_at_utc: string;
}

export interface ReportOptions {
  includeStats?: boolean;
  includeSource?: boolean;
}

export interface GenerateReportRequestBody {
  format?: ReportFormat;
  startDate: string;
  endDate: string;
  preset: ReportPreset;
  options?: ReportOptions;
  plannedShifts?: PlannedShiftItem[];
}

export interface ShiftSummaryItem {
  date: string;
  clockInUtc: string;
  clockOutUtc: string;
  startTimeLocal: string;
  endTimeLocal: string;
  durationMinutes: number;
  durationHoursDecimal: number;
  durationFormatted: string;
  source: EventSource;
  location?: WorkLocation;
}

export interface ReportStats {
  totalHours: number;
  totalHoursFormatted: string;
  totalShifts: number;
  totalDays: number;
  averageShiftMinutes: number;
  averageShiftFormatted: string;
  longestShiftMinutes: number;
  longestShiftFormatted: string;
}

export interface ReportMetadata {
  filename: string;
  sizeBytes: number;
  uploadedAtUtc: string;
  preset: ReportPreset;
  month: string;
  downloadUrl?: string;
}
