# Work Hours Tracker

Personal single-user work hours tracker (`v1.3.2`) built with Flutter (Android, Web, and native Android home-screen widget) and a Cloudflare Worker API backed by D1 and R2. Generates monthly `.xlsx` timesheets and Polish contract `.docx` attendance reports in pure TypeScript with zero runtime npm dependencies.

## Layout

- `app/` — Flutter client (`flutter_riverpod`, Android + Web)
- `worker/` — Cloudflare Worker API, D1 migrations, R2 report generators, Vitest suite
- `bruno/` — Bruno API collection (`local`, `staging`, and `production` environments covering `/api/v1/*`)
- `screenshots/` — UI screenshots

## Contract Profile Schema

Private R2 metadata (`templates/contract-profile.json`, never committed):

```json
{
  "contractorName": "Jan Kowalski",
  "contractDate": "01.01.2026",
  "hourlyRatePln": 50,
  "monthlyHours": 80,
  "grossAmountPln": 4000,
  "issuePlace": "Wrocław"
}
```

## Verification

```bash
# Worker
cd worker && npm run typecheck && npm test

# Flutter
cd app && flutter analyze && flutter test
```

## Screenshots

| Main Dashboard (Clocked Out) | Active Shift (Clocked In) |
| :---: | :---: |
| ![Main Dashboard](screenshots/main-screen.png) | ![Active Shift](screenshots/clocked-in.png) |

| Shift Duration & Location | Custom Time Offsets |
| :---: | :---: |
| ![Shift Duration & Location](screenshots/shift-duration-location.png) | ![Custom Time Offsets](screenshots/clock-in-out-custom.png) |

| Recent Shifts & History | Multi-Environment Settings |
| :---: | :---: |
| ![Recent Shifts](screenshots/recent-shifts.png) | ![Settings](screenshots/settings.png) |
