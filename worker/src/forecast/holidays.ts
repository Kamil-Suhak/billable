export interface HolidayEntry {
  date: string; // 'YYYY-MM-DD'
  name: string;
}

function pad2(n: number): string {
  return String(n).padStart(2, '0');
}

function formatYmd(year: number, month: number, day: number): string {
  return `${year}-${pad2(month)}-${pad2(day)}`;
}

function addDaysUtc(year: number, month: number, day: number, delta: number): string {
  const d = new Date(Date.UTC(year, month - 1, day + delta));
  return formatYmd(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate());
}

/** Anonymous Gregorian Computus algorithm — exact for all Gregorian years. */
export function getEasterSunday(year: number): { year: number; month: number; day: number } {
  const a = year % 19;
  const b = Math.floor(year / 100);
  const c = year % 100;
  const d = Math.floor(b / 4);
  const e = b % 4;
  const f = Math.floor((b + 8) / 25);
  const g = Math.floor((b - f + 1) / 3);
  const h = (19 * a + b - d - g + 15) % 30;
  const i = Math.floor(c / 4);
  const k = c % 4;
  const l = (32 + 2 * e + 2 * i - h - k) % 7;
  const m = Math.floor((a + 11 * h + 22 * l) / 451);
  const month = Math.floor((h + l - 7 * m + 114) / 31);
  const day = ((h + l - 7 * m + 114) % 31) + 1;
  return { year, month, day };
}

/**
 * Returns all 14 statutory Polish public holidays for the given year
 * (including Dec 24 Wigilia, enacted effective 2025).
 */
export function getPolishHolidays(year: number): Map<string, string> {
  const easter = getEasterSunday(year);
  const entries: Array<[string, string]> = [
    [formatYmd(year, 1, 1), 'Nowy Rok'],
    [formatYmd(year, 1, 6), 'Święto Trzech Króli'],
    [formatYmd(easter.year, easter.month, easter.day), 'Wielkanoc'],
    [addDaysUtc(easter.year, easter.month, easter.day, 1), 'Poniedziałek Wielkanocny'],
    [formatYmd(year, 5, 1), 'Święto Pracy'],
    [formatYmd(year, 5, 3), 'Święto Konstytucji 3 Maja'],
    [addDaysUtc(easter.year, easter.month, easter.day, 49), 'Zielone Świątki'],
    [addDaysUtc(easter.year, easter.month, easter.day, 60), 'Boże Ciało'],
    [formatYmd(year, 8, 15), 'Wniebowzięcie NMP'],
    [formatYmd(year, 11, 1), 'Wszystkich Świętych'],
    [formatYmd(year, 11, 11), 'Święto Niepodległości'],
    [formatYmd(year, 12, 24), 'Wigilia Bożego Narodzenia'],
    [formatYmd(year, 12, 25), 'Boże Narodzenie (1. dzień)'],
    [formatYmd(year, 12, 26), 'Boże Narodzenie (2. dzień)'],
  ];
  return new Map(entries);
}
