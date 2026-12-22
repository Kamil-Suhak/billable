export interface ContractRegime {
  id: string;              // e.g. 'regime-2026-10', 'regime-2027-01'
  effectiveFrom: string;   // 'YYYY-MM-DD' (Europe/Warsaw), inclusive
  monthlyHours: number;    // e.g. 80, 120
  hourlyRatePln: number;
  grossAmountPln?: number; // Optional override; defaults to monthlyHours * hourlyRatePln
  contractDate?: string;   // Optional annex/contract signing date override
  label?: string;          // Optional UI label e.g. 'Internship 120h'
}

export interface ContractProfile {
  contractorName: string;
  contractDate: string;
  hourlyRatePln: number;
  monthlyHours: number;
  grossAmountPln?: number;
  issuePlace?: string;
  regimes?: ContractRegime[]; // Sorted ascending by effectiveFrom
}

export interface ContractAssetMeta {
  exists: boolean;
  sizeBytes?: number;
  uploadedAtUtc?: string;
}

export interface ContractAssetsInfo {
  signature: ContractAssetMeta;
  template: ContractAssetMeta;
}

export interface ContractProfileResponse extends ContractProfile {
  assets?: ContractAssetsInfo;
}

/**
 * Resolves the active regime for a given YYYY-MM-DD or YYYY-MM key.
 * For YYYY-MM, evaluates at the 1st of that month (YYYY-MM-01).
 */
export function resolveRegimeForDate(
  profile: ContractProfile,
  dateOrMonthKey: string
): ContractRegime {
  const dateKey = dateOrMonthKey.length === 7 ? `${dateOrMonthKey}-01` : dateOrMonthKey;
  const regimes = [...(profile.regimes ?? [])].sort((a, b) =>
    a.effectiveFrom.localeCompare(b.effectiveFrom)
  );

  let matched: ContractRegime | undefined;
  for (const r of regimes) {
    if (r.effectiveFrom <= dateKey) {
      matched = r;
    } else {
      break;
    }
  }

  if (matched) return matched;

  return {
    id: 'legacy-default',
    effectiveFrom: '2000-01-01',
    monthlyHours: profile.monthlyHours,
    hourlyRatePln: profile.hourlyRatePln,
    grossAmountPln: profile.grossAmountPln,
    contractDate: profile.contractDate,
  };
}

/**
 * Returns an effective flat ContractProfile with scalar fields resolved for a
 * given YYYY-MM-DD or YYYY-MM key, avoiding stale parent grossAmountPln bleed.
 */
export function materializeProfileForDate(
  profile: ContractProfile,
  dateOrMonthKey: string
): ContractProfile {
  const regime = resolveRegimeForDate(profile, dateOrMonthKey);
  const grossAmountPln =
    regime.grossAmountPln ??
    Math.round(regime.monthlyHours * regime.hourlyRatePln * 100) / 100;

  return {
    ...profile,
    monthlyHours: regime.monthlyHours,
    hourlyRatePln: regime.hourlyRatePln,
    grossAmountPln,
    contractDate: regime.contractDate ?? profile.contractDate,
  };
}

export function isValidYmd(dateStr: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(dateStr)) return false;
  const [y, m, d] = dateStr.split('-').map((n) => parseInt(n, 10));
  if (m < 1 || m > 12 || d < 1 || d > 31) return false;
  const check = new Date(Date.UTC(y, m - 1, d));
  return (
    check.getUTCFullYear() === y &&
    check.getUTCMonth() === m - 1 &&
    check.getUTCDate() === d
  );
}
