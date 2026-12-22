export type ForecastStrategy = 'habit' | 'frontload' | 'compact';

export interface CandidateDay {
  date: string;        // 'YYYY-MM-DD'
  weekday: number;     // 0=Mon .. 6=Sun
  isHoliday: boolean;
  holidayName?: string;
  workProb: number;    // 0..1
  usualHours: number;  // EB posterior mean
  flexStd: number;     // EB posterior std (>= 0.6)
  officeProb: number;  // 0..1
}

export interface OptimizerInput {
  candidates: CandidateDay[]; // Auto (unlocked) remaining days only
  remainingMinutes: number;   // Goal - recorded - activeTarget - pinned
  maxNewDays: number;         // Math.max(0, 23 - recordedUniqueDays - pinnedNewDays)
  strategy: ForecastStrategy;
  roundingMinutes: 30 | 60;
  minShiftHours?: number;     // Default 2.0 (compact: 4.0)
  maxShiftHours?: number;     // Default 9.0 (compact: 9.5)
}

export interface ProposedShift {
  date: string;
  minutes: number; // Exact planned minutes (0 if not selected)
  suggestedLocation: 'in-office' | 'remote';
  locationConfidence: number; // 0..1
  usualHours: number;
  state: 'auto' | 'pinned' | 'excluded';
  isHoliday: boolean;
  holidayName?: string;
}

export interface OptimizerResult {
  shifts: ProposedShift[];
  isFeasible: boolean;
  infeasibleReason: string | null;
  parityAdjustedDate: string | null;
  pressure: number;
}

function clamp(val: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, val));
}

function toBaseProposed(day: CandidateDay, minutes: number): ProposedShift {
  const isOffice = day.officeProb >= 0.5;
  return {
    date: day.date,
    minutes,
    suggestedLocation: isOffice ? 'in-office' : 'remote',
    locationConfidence: Number((isOffice ? day.officeProb : 1 - day.officeProb).toFixed(3)),
    usualHours: day.usualHours,
    state: 'auto',
    isHoliday: day.isHoliday,
    ...(day.holidayName ? { holidayName: day.holidayName } : {}),
  };
}

/**
 * Two-stage constrained optimizer:
 * - Stage A: Select top K non-holiday auto days within the 23-row Załącznik cap.
 * - Stage B: Lagrange water-filling ("rubber band") binary search over pressure
 *   with parity-aware 30m/60m rounding and exact-sum repair.
 */
export function optimizeSchedule(input: OptimizerInput): OptimizerResult {
  const {
    candidates,
    remainingMinutes,
    maxNewDays,
    strategy,
    roundingMinutes,
  } = input;

  const defaultMinHours = strategy === 'compact' ? 4.0 : 2.0;
  const defaultMaxHours = strategy === 'compact' ? 9.5 : 9.0;
  const minShiftHours = input.minShiftHours ?? defaultMinHours;
  const maxShiftHours = input.maxShiftHours ?? defaultMaxHours;

  const chronological = [...candidates].sort((a, b) => a.date.localeCompare(b.date));

  if (remainingMinutes === 0) {
    return {
      shifts: chronological.map((d) => toBaseProposed(d, 0)),
      isFeasible: true,
      infeasibleReason: null,
      parityAdjustedDate: null,
      pressure: 0,
    };
  }

  if (remainingMinutes < 0) {
    return {
      shifts: chronological.map((d) => toBaseProposed(d, 0)),
      isFeasible: false,
      infeasibleReason: `Recorded and pinned hours exceed monthly goal by ${Math.abs(remainingMinutes)} minutes.`,
      parityAdjustedDate: null,
      pressure: 0,
    };
  }

  const eligible = chronological.filter((d) => !d.isHoliday);
  if (eligible.length === 0 || maxNewDays <= 0) {
    return {
      shifts: chronological.map((d) => toBaseProposed(d, 0)),
      isFeasible: false,
      infeasibleReason:
        maxNewDays <= 0
          ? 'Reached the 23-day Załącznik table limit with hours still remaining.'
          : 'No available auto days left to schedule remaining hours.',
      parityAdjustedDate: null,
      pressure: 0,
    };
  }

  const remainingHours = remainingMinutes / 60;
  const minShiftMinutes = Math.round(minShiftHours * 60);
  const maxShiftMinutes = Math.round(maxShiftHours * 60);
  // Step-aligned max shift capacity guarantees integer-hour Załącznik feasibility (e.g. 9h max for 60m rounding even if raw maxShiftHours is 9.5).
  const stepMaxShiftMinutes = Math.max(
    roundingMinutes,
    Math.floor(maxShiftMinutes / roundingMinutes) * roundingMinutes
  );

  // Allow a single closing shift shorter than minShiftHours when the remaining balance is tiny
  const effectiveMinHours =
    remainingMinutes < minShiftMinutes ? Math.max(0.5, remainingHours) : minShiftHours;
  const effectiveMinMinutes = Math.min(minShiftMinutes, remainingMinutes);

  const kMin = Math.max(1, Math.ceil(remainingMinutes / stepMaxShiftMinutes));
  const rawKMax =
    remainingMinutes < minShiftMinutes
      ? 1
      : Math.floor(remainingHours / effectiveMinHours);
  const kMax = Math.min(eligible.length, maxNewDays, Math.max(1, rawKMax));

  if (kMin > eligible.length || kMin > maxNewDays) {
    const capacityMinutes = Math.min(eligible.length, maxNewDays) * stepMaxShiftMinutes;
    return {
      shifts: chronological.map((d) => toBaseProposed(d, 0)),
      isFeasible: false,
      infeasibleReason:
        kMin > maxNewDays
          ? `Cannot fit ${remainingMinutes}m into ${maxNewDays} remaining Załącznik rows (max ${capacityMinutes}m).`
          : `Cannot fit ${remainingMinutes}m into ${eligible.length} available days (max ${capacityMinutes}m).`,
      parityAdjustedDate: null,
      pressure: 0,
    };
  }

  // Stage A: Score candidates chronologically
  const n = eligible.length;
  const scored = eligible.map((day, idx) => {
    let score: number;
    if (strategy === 'frontload') {
      score = day.workProb + 0.35 * (1 - idx / Math.max(1, n - 1));
    } else if (strategy === 'compact') {
      score = day.workProb * 0.6 + (day.usualHours / 8.0) * 0.4;
    } else {
      score = day.workProb;
    }
    return { day, score };
  });

  scored.sort((a, b) => {
    if (Math.abs(b.score - a.score) > 1e-9) return b.score - a.score;
    return a.day.date.localeCompare(b.day.date);
  });

  const expectedDays = clamp(
    eligible.reduce((acc, d) => acc + d.workProb, 0),
    kMin,
    kMax
  );

  let chosenK = kMin;
  if (strategy === 'compact') {
    chosenK = clamp(kMin, kMin, kMax);
  } else {
    let bestCost = Number.POSITIVE_INFINITY;
    let runningUsual = 0;
    for (let k = 1; k <= kMax; k++) {
      runningUsual += scored[k - 1].day.usualHours;
      if (k < kMin) continue;
      const cost = Math.abs(runningUsual - remainingHours) + 0.15 * Math.abs(k - expectedDays);
      if (cost < bestCost) {
        bestCost = cost;
        chosenK = k;
      }
    }
  }

  const selected = scored
    .slice(0, chosenK)
    .map((s) => s.day)
    .sort((a, b) => a.date.localeCompare(b.date));

  // Stage B: Lagrange water-filling ("rubber band") binary search
  const stepMaxShiftHours = stepMaxShiftMinutes / 60;
  const computeRawHours = (pressure: number): number[] =>
    selected.map((day, idx) => {
      const frontBias =
        strategy === 'frontload'
          ? 0.5 * (1 - (2 * idx) / Math.max(1, selected.length - 1))
          : 0;
      const stretched = day.usualHours + frontBias + pressure * (day.flexStd * day.flexStd);
      return clamp(stretched, effectiveMinHours, stepMaxShiftHours);
    });

  let lo = -10;
  let hi = 10;
  let pressure = 0;
  for (let iter = 0; iter < 40; iter++) {
    pressure = (lo + hi) / 2;
    const sumH = computeRawHours(pressure).reduce((a, b) => a + b, 0);
    if (sumH < remainingHours) {
      lo = pressure;
    } else {
      hi = pressure;
    }
  }

  const rawMinutes = computeRawHours(pressure).map((h) => h * 60);

  // Order indices by highest flexStd descending (stable tie-break: earlier date)
  const flexOrder = selected
    .map((d, idx) => ({ idx, flex: d.flexStd, date: d.date }))
    .sort((a, b) => {
      if (Math.abs(b.flex - a.flex) > 1e-9) return b.flex - a.flex;
      return a.date.localeCompare(b.date);
    })
    .map((item) => item.idx);

  const highestFlexIdx = flexOrder[0];
  let parityAdjustedDate: string | null = null;
  let roundedMinutes: number[];

  if (selected.length === 1) {
    // Single selected day gets the exact remaining balance
    if (roundingMinutes === 60 && remainingMinutes % 60 !== 0) {
      parityAdjustedDate = selected[0].date;
    }
    roundedMinutes = [remainingMinutes];
  } else {
    const step = roundingMinutes;
    const subRemainder = remainingMinutes % step;
    const targetPool = remainingMinutes - subRemainder;

    // Reserve parity offset (e.g. 30m when step=60 and remainingMinutes ends in :30)
    // on the highest-flex day so the remaining pool is an exact multiple of `step`.
    let parityOffset = 0;
    const adjustedRaw = [...rawMinutes];
    if (subRemainder !== 0) {
      parityOffset = subRemainder;
      parityAdjustedDate = selected[highestFlexIdx].date;
      adjustedRaw[highestFlexIdx] = Math.max(0, adjustedRaw[highestFlexIdx] - parityOffset);
    }

    // Clamp each day to valid step bounds relative to its parity offset
    const dayMin = (idx: number): number => {
      if (idx === highestFlexIdx) {
        return Math.max(0, effectiveMinMinutes - parityOffset);
      }
      return effectiveMinMinutes;
    };
    const dayMax = (idx: number): number => {
      if (idx === highestFlexIdx) {
        return Math.max(0, stepMaxShiftMinutes - parityOffset);
      }
      return stepMaxShiftMinutes;
    };

    const floored = adjustedRaw.map((m, idx) => {
      const f = Math.floor(m / step) * step;
      return clamp(f, Math.ceil(dayMin(idx) / step) * step, Math.floor(dayMax(idx) / step) * step);
    });

    const remainders = adjustedRaw.map((m, idx) => ({
      idx,
      rem: m - floored[idx],
      flex: selected[idx].flexStd,
    }));

    let currentSum = floored.reduce((a, b) => a + b, 0);
    let diff = targetPool - currentSum;

    // Distribute +step ticks to largest remainders first
    if (diff > 0) {
      const upOrder = [...remainders].sort((a, b) => {
        if (Math.abs(b.rem - a.rem) > 1e-6) return b.rem - a.rem;
        return b.flex - a.flex;
      });
      let safety = 0;
      while (diff >= step && safety < 500) {
        let progressed = false;
        for (const item of upOrder) {
          if (diff < step) break;
          if (floored[item.idx] + step <= dayMax(item.idx)) {
            floored[item.idx] += step;
            diff -= step;
            progressed = true;
          }
        }
        if (!progressed) break;
        safety++;
      }
    } else if (diff < 0) {
      const downOrder = [...remainders].sort((a, b) => {
        if (Math.abs(a.rem - b.rem) > 1e-6) return a.rem - b.rem;
        return b.flex - a.flex;
      });
      let safety = 0;
      while (diff <= -step && safety < 500) {
        let progressed = false;
        for (const item of downOrder) {
          if (diff > -step) break;
          if (floored[item.idx] - step >= dayMin(item.idx)) {
            floored[item.idx] -= step;
            diff += step;
            progressed = true;
          }
        }
        if (!progressed) break;
        safety++;
      }
    }

    roundedMinutes = floored.map((m, idx) => (idx === highestFlexIdx ? m + parityOffset : m));

    // Final exact-sum repair adjusting highest-flex days within [effectiveMinMinutes, maxShiftMinutes]
    let finalDrift = remainingMinutes - roundedMinutes.reduce((a, b) => a + b, 0);
    let repairSafety = 0;
    while (finalDrift !== 0 && repairSafety < 500) {
      const unit = Math.abs(finalDrift) >= step ? step : Math.abs(finalDrift);
      const sign = finalDrift > 0 ? 1 : -1;
      let progressed = false;
      for (const idx of flexOrder) {
        const nextVal = roundedMinutes[idx] + sign * unit;
        if (nextVal >= effectiveMinMinutes && nextVal <= stepMaxShiftMinutes) {
          roundedMinutes[idx] = nextVal;
          finalDrift -= sign * unit;
          progressed = true;
          break;
        }
      }
      if (!progressed) break;
      repairSafety++;
    }
  }

  const assignedMap = new Map<string, number>();
  for (let i = 0; i < selected.length; i++) {
    assignedMap.set(selected[i].date, roundedMinutes[i]);
  }

  const finalSum = roundedMinutes.reduce((a, b) => a + b, 0);
  const isFeasible = finalSum === remainingMinutes;

  return {
    shifts: chronological.map((day) => toBaseProposed(day, assignedMap.get(day.date) ?? 0)),
    isFeasible,
    infeasibleReason: isFeasible
      ? null
      : `Could not match exact remaining balance (${finalSum}m assigned vs ${remainingMinutes}m required).`,
    parityAdjustedDate,
    pressure: Number(pressure.toFixed(4)),
  };
}
