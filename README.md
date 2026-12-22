# Billable

Personal single-user work hours tracker (`v3.0.0`) built with Flutter (Android & Web), native Android home-screen forecast widget + Live Updates overlay, and a Cloudflare Worker API backed by D1 and R2. Generates monthly `.xlsx` timesheets and Polish contract `.docx` attendance reports in pure TypeScript with zero runtime npm dependencies.

## Highlights

- **Forecasting & Versioned Contracts** — Monthly goal forecasting with pinned shifts, habit-based autofill, effective-dated contracts, reusable `.docx` templates, signature preview, and atomic shift-location switching.
- **Cobalt Instrument UI** — Clean dark presentation layer with flowing ambient location hue (`Office` = amber, `Remote` = emerald, `Planned` = indigo, `Completed` = silver), collapsible monthly history, 90-day stats & patterns, and unified report builder.
- **Android Native Surfaces** — Read-only Mon–Sun Forecast Widget (`ETag`/`304` cached), Android 17 Live Updates (`Details` & `Clock out`, location-tinted), Cobalt Compose floating overlay card, adaptive + monochrome launcher icons, and `AndroidKeyStore` AES-GCM credential storage (`BillableStore`).
- **Offline Demo Mode** — Toggle between `Live` and fully offline `Demo` directly in Settings.

## Layout

- `app/` — Flutter client (`flutter_riverpod`, Android + Web, `Billable` v3.0.0)
- `app/android/` — Native Kotlin widget, Live Update sync, Compose floating overlay, reminder alarms, adaptive/monochrome icons
- `worker/` — Cloudflare Worker API, D1 migrations, forecasting engine, R2 report generators, Vitest suite
- `bruno/` — Bruno API collection covering `/api/v1/*`

## Verification

```bash
# Worker
cd worker && npm run typecheck && npm test

# Flutter
cd app && flutter analyze --no-fatal-infos && flutter test
cd app && flutter build web --release
```
