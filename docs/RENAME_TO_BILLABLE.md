# Rename to Billable — Cutover Checklist

This document lists the manual steps required to finish moving from **Work Hours Tracker** (`work-hours-tracker` / `work-hours-api`) to **Billable** (`billable` / `billable-api`) with zero data loss.

Existing Cloudflare D1 databases (`work-hours-prod`, `work-hours-staging`), R2 buckets (`work-hours-reports`, `work-hours-reports-staging`), and archived R2 report filenames (`work-hours-YYYY-MM-*.xlsx`) are intentionally kept intact in `worker/wrangler.jsonc` so `billable-api` reads live data immediately upon deploy.

## 1. GitHub Repository & Local Remote

- [ ] Rename the GitHub repository from `Kamil-Suhak/work-hours-tracker` to `Kamil-Suhak/billable` (GitHub preserves redirects automatically).
- [ ] Update your local git remote:
  ```bash
  git remote set-url origin https://github.com/Kamil-Suhak/billable.git
  ```
- [ ] Verify GitHub Actions secrets/environments (`CLOUDFLARE_API_TOKEN`, `CLOUDFLARE_ACCOUNT_ID`, Android keystore secrets) are still intact under `staging` and `production`.

## 2. Cloudflare Workers & Routes

- [ ] Merge `refactor/rename-billable` into `main` to deploy `billable-api-staging` and `billable-api` (or run `wrangler deploy --env staging` and `wrangler deploy` from `worker/`).
- [ ] Verify live endpoints:
  - Production: `https://billable-api.kamilsuhak.workers.dev`
  - Staging: `https://billable-api-staging.kamilsuhak.workers.dev`
- [ ] If you use a custom domain or Worker route, point it from `work-hours-api` to `billable-api`.
- [ ] Once verified, **delete the old `work-hours-api` and `work-hours-api-staging` Workers** in the Cloudflare dashboard so the monthly cron trigger (`0 0 1 * *`) does not run twice against the same D1/R2 resources.

## 3. Android App & Home-Screen Widget

Because `applicationId` changed from `com.workhours.tracker` to `com.billable.app`, Android treats **Billable** as a **fresh app** installed alongside the old one.

- [ ] Tag a release (e.g. `v1.4.0`) or build the signed release APK, then install Billable on your phone.
- [ ] Open Billable → Settings and enter:
  - API URL: `https://billable-api.kamilsuhak.workers.dev`
  - Your existing device token (unchanged in D1).
- [ ] Re-add the home-screen widget and remove the old widget.
- [ ] Re-enable notification/reminder permissions if prompted.
- [ ] Once confirmed working, uninstall the old **Work Hours** app.

## 4. Web / PWA

- [ ] Open `https://billable-api.kamilsuhak.workers.dev`, update any bookmarks or installed PWAs, and re-enter your device token (browser storage is scoped per origin).

## 5. Local Folder & Obsidian Vault

- [ ] Rename the local repository directory:
  ```bash
  mv ~/code/projects/work-hours-tracker ~/code/projects/billable
  ```
- [ ] Rename the Obsidian vault project folder and hub note:
  - `~/notes/wiki/Projects/work-hours-tracker/` → `~/notes/wiki/Projects/billable/`
  - `work-hours-tracker.md` → `billable.md` (and update tags/links/worker names inside).

## Optional Later Cleanup (Not Required for Cutover)

- **D1 databases & R2 buckets**: Remaining references to `work-hours-prod`, `work-hours-staging`, `work-hours-reports`, and `work-hours-reports-staging` in `worker/wrangler.jsonc`, `worker/package.json`, `worker/scripts/`, `worker/sql/`, and `.github/workflows/deploy-worker.yml` are intentional. If you later want to rename them, create the new resources, export/import D1 SQL and copy R2 objects (including private `templates/*`), update bindings/scripts, and retire the old ones.
- **Archived report filenames**: Generated `.xlsx` reports keep the `work-hours-*` prefix and download regex in `worker/src/index.ts` and `worker/src/reports/report_service.ts` so historical files in R2 remain downloadable without renaming objects.
