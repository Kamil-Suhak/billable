import type { CandidateDay } from './optimizer';

export interface SimulationInput {
  candidates: CandidateDay[];          // Remaining non-holiday, non-excluded days (excluding pinned)
  pinnedShifts: Record<string, number>; // Date -> minutes (deterministic)
  startMinutes: number;                // Recorded + active projected minutes so far
  goalMinutes: number;
  rollouts?: number;                   // Default 500
  seed?: number;                       // Deterministic seed
}

export interface SimulationResult {
  goalHitProbability: number;        // 0..1
  projectedFinishDate: string | null; // Median date where cumulative hours cross goalMinutes
  unconstrainedP50Hours: number;
}

/** Deterministic Mulberry32 PRNG so pace telemetry is reproducible across identical inputs. */
function createRng(seed: number): () => number {
  let state = seed >>> 0;
  return () => {
    state = (state + 0x6d2b79f5) >>> 0;
    let t = Math.imul(state ^ (state >>> 15), 1 | state);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function hashSeed(str: string): number {
  let h = 2166136261 >>> 0;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619) >>> 0;
  }
  return h;
}

function sampleStandardNormal(rng: () => number): number {
  const u1 = Math.max(1e-7, rng());
  const u2 = rng();
  return Math.sqrt(-2.0 * Math.log(u1)) * Math.cos(2.0 * Math.PI * u2);
}

/**
 * Runs a lightweight deterministic Monte Carlo simulation (N = 500) returning
 * compact pace telemetry: hit probability, median finish date, and P50 hours.
 */
export function runPaceSimulation(input: SimulationInput): SimulationResult {
  const {
    candidates,
    pinnedShifts,
    startMinutes,
    goalMinutes,
    rollouts = 500,
  } = input;

  if (startMinutes >= goalMinutes) {
    return {
      goalHitProbability: 1.0,
      projectedFinishDate: null,
      unconstrainedP50Hours: Number((startMinutes / 60).toFixed(1)),
    };
  }

  const timelineDates = new Set<string>();
  const candByDate = new Map<string, CandidateDay>();
  for (const c of candidates) {
    if (c.isHoliday) continue;
    timelineDates.add(c.date);
    candByDate.set(c.date, c);
  }
  for (const [date, mins] of Object.entries(pinnedShifts)) {
    if (mins > 0) {
      timelineDates.add(date);
    }
  }

  const sortedDates = Array.from(timelineDates).sort((a, b) => a.localeCompare(b));
  if (sortedDates.length === 0) {
    const deterministicEnd = startMinutes;
    return {
      goalHitProbability: deterministicEnd >= goalMinutes ? 1.0 : 0.0,
      projectedFinishDate: null,
      unconstrainedP50Hours: Number((deterministicEnd / 60).toFixed(1)),
    };
  }

  const seed =
    input.seed ??
    hashSeed(
      `${startMinutes}|${goalMinutes}|${sortedDates.join(',')}|${JSON.stringify(pinnedShifts)}`
    );
  const rng = createRng(seed);

  let hits = 0;
  const finishIndices: number[] = [];
  const finalTotals: number[] = [];

  for (let r = 0; r < rollouts; r++) {
    let cumMinutes = startMinutes;
    let finishIdx = -1;

    for (let i = 0; i < sortedDates.length; i++) {
      const date = sortedDates[i];
      if (Object.prototype.hasOwnProperty.call(pinnedShifts, date)) {
        cumMinutes += Math.max(0, pinnedShifts[date]);
      } else {
        const day = candByDate.get(date);
        if (day && rng() < day.workProb) {
          const sampledHours = Math.max(
            1.0,
            Math.min(10.0, day.usualHours + sampleStandardNormal(rng) * day.flexStd)
          );
          cumMinutes += Math.round(sampledHours * 60);
        }
      }

      if (finishIdx === -1 && cumMinutes >= goalMinutes) {
        finishIdx = i;
      }
    }

    if (cumMinutes >= goalMinutes) {
      hits += 1;
    }
    if (finishIdx !== -1) {
      finishIndices.push(finishIdx);
    }
    finalTotals.push(cumMinutes);
  }

  finalTotals.sort((a, b) => a - b);
  const p50Minutes = finalTotals[Math.floor(finalTotals.length / 2)];

  let projectedFinishDate: string | null = null;
  if (finishIndices.length > 0) {
    finishIndices.sort((a, b) => a - b);
    const medianIdx = finishIndices[Math.floor(finishIndices.length / 2)];
    projectedFinishDate = sortedDates[medianIdx];
  }

  return {
    goalHitProbability: Number((hits / rollouts).toFixed(3)),
    projectedFinishDate,
    unconstrainedP50Hours: Number((p50Minutes / 60).toFixed(1)),
  };
}
