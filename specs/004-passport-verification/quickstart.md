# Quickstart — validating 004 passport verification

Validation guide, staging first, then the production **test template**. Templates 8–11 are untouched until §5.
Secrets are referenced as `$VAR`, never printed.

## 0. Prerequisites

- Image `ghcr.io/lucouto/docuseal-ccn:3.2.4-ccn.10` (or the RC tag) deployed on staging with `staging-deploy-tag.sh`.
- Env on the DocuSeal service (Coolify, set by Luciano): `CCN_AZURE_DI_ENDPOINT`, `CCN_AZURE_DI_KEY`
  (same Azure resource as WF2), optional `CCN_PASSPORT_MAX_AZURE_BYTES`.
- Specimen passport images (published government samples) in the ops repo `test-data/` folder (git-ignored): one
  valid, one expired, one with a long given-name list, plus a photo of a blank page.
- n8n WF5 imported and **inactive** on production until §4.

## 1. Automated (CI)

`rspec spec/requests/ccn_passport_verification_spec.rb spec/lib/ccn/passport_comparison_spec.rb
spec/lib/ccn/passport_reader_spec.rb` — Azure stubbed with WebMock from anonymised fixtures. Must cover: match,
corrections accept/refuse, unreadable ×3, service error and timeout, expiry/age, other_person, attempt cap, files
purged, readonly bypass refused through the upstream endpoint, completion refused without verification
(`ID Not Verified`), staff validation, webhook payload per outcome. Plus rubocop, erb_lint, eslint, brakeman.

## 2. Staging (no e-mail, no production data)

1. Clone template 10 into folder `WYD 2027 — TEST`:
   `POST /api/templates/10/clone` → note the new id `T`.
2. Add the verification field and its configuration: `GET /api/templates/T`, modify, then `PUT` the **full** `fields`
   list (the API replaces it): the `verification` field per data-model §1 (`readonly: true`, `preferences.ccn_passport`
   with the template's mapping, `test: true`, `min_expiry: 2028-02-10`), `Passport photo` read-only. GET diff = only
   those changes.
3. Subscribe a request-bin URL to `ccn.passport_verification` with `POST /api/ccn/webhooks`.
4. For each scenario create a submission (`POST /api/submissions`, `send_email: false`), open the `/s/:slug` link on a
   phone (and once on a desktop), and check:

| # | Pre-fill vs specimen | Expected |
|---|---|---|
| S1 | identical | "verified", signature unlocked, completion OK, audit trail "Identity verification: Verified", `Passport photo` = the specimen file only, webhook `verified` |
| S2 | wrong number, missing given name | 2 differences; accept → page shows passport values, signs; result PDF shows passport values; webhook `corrected` with both |
| S3 | as S2 | refuse → blocked, cannot sign, webhook `blocked/refused` once |
| S4 | blank page ×3 | retake advice ×2, then "try later"; webhook `blocked/unreadable` once; earlier files purged |
| S5 | expired specimen | "renew your passport (valid until at least 10/02/2028)"; webhook `blocked/expired` |
| S6 | other surname and birth date | no corrections; webhook `blocked/other_person` |
| S7 | Azure key wrong (env) | "temporarily unavailable"; attempt not counted; second failure → webhook `blocked/service_unavailable` |
| S8 | any blocked | `POST /api/ccn/submitters/:id/passport_verification` staff_validated → form opens without passport step, signs, audit trail verified |
| S9 | — | `curl -X PUT /s/:slug` with `completed=true` before verification → 422 `ID Not Verified`; posting a value for the verification field → 422 `Read-only field` |
| S11 | as S2, two tabs | accept in one tab, save a step in the other: corrected values survive (pin); stale decision → `not_allowed` |
| S12 | — | staff endpoint with an editor token → 403; on an `expired` block → 422 `final_policy_block` |
| S10 | — | submission created **before** the template change keeps the old flow |

5. `staging-s5-check.sh` (new, ops repo) automates S9, S10, the API contract and the webhook payload shape.

## 3. Production — test template only

1. Same as §2.1–2.2 on production (folder `WYD 2027 — TEST`, `test: true`). Confirm WF1 cannot select it (its
   `TEMPLATE` map only holds 8–11).
2. Activate WF5 with the production webhook; Billetweb writes are dry runs for `template.test`.
3. Run S1–S8 with specimens on a real phone (iPhone Safari and an Android Chrome): Notion test record, Drive folder,
   Brevo e-mail in contact@wyd2027.org (check the inbox, not only Brevo's log), Slack line, dry-run Billetweb request
   recorded in Notion.
4. Luciano reviews and confirms.

## 4. n8n changes go live

WF2 (outcome from the staff GET instead of Azure for passport forms, alert when a passport form completes without an
outcome, keep the validated passport out of "Superseded"), WF2b (`Stage = Blocked` + `Needs review` keyed on
`Blocked submitter` → corrected form, staff-validated; dry run on every Billetweb write for test templates), WF1
(idempotent resend: store `Replacement submission` → staff API → invite). Test template ids allow-listed in WF1, WF2,
WF2b and WF5. Each change exported before editing; tested on the test template.

## 5. Templates 8–11

After Luciano's explicit go: apply §2.2 to 8–11 (Pack 1: `min_expiry 2028-02-10`; Pack 2: `2028-02-08`; `test:
false`); `GET` diff before/after shows only the added field, the read-only `Passport photo` and the preference. Watch
the first real signatures (Notion, Drive, Billetweb) and, before any image rollback, remove the passport field from 8–11 **and** patch or re-send pending forms whose
snapshot contains it (research V12), then roll back with `prod-deploy-compose.sh`.
