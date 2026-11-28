# Implementation Plan: Passport verification inside the signing form

**Branch**: `ccn` (spec directory `004-passport-verification`) | **Date**: 2026-11-28 | **Spec**: [spec.md](spec.md)

**Input**: Feature specification from `specs/004-passport-verification/spec.md`

## Summary

Add a passport step before the signature in DocuSeal forms whose template enables it. The step reuses upstream's
dormant `verification` field type — whose server-side completion gate (`ID Not Verified`), event types and audit-trail
line already exist in the open-source build — and supplies the missing server side: the signer uploads a photo or PDF,
a background job reads it with Azure Document Intelligence (same resource and comparison rules as n8n WF2 today), the
signer sees the comparison, accepts or refuses corrections that the server writes from its own reading, and the step
records `complete_verification` only when form and passport agree. Outcomes reach n8n through a fork webhook event; a
new workflow (WF5) files the passport, updates Notion and Billetweb (dry run on the test template) and alerts support
by e-mail and Slack. Staff unblock a signer through an admin endpoint used by WF1 when it re-sends a corrected form.
Release: staging → production test template → (Luciano's go) templates 8–11.

## Technical Context

**Language/Version**: Ruby 4.0.5 / Rails (upstream DocuSeal 3.2.4); Vue 3 for the signing form

**Primary Dependencies**: existing only — Faraday (Azure HTTP), ruby-vips (downscaling), Sidekiq (embedded), ActiveStorage,
`qr-creator` (JS). No new gem or npm package.

**Storage**: one new table `ccn_passport_verifications` (additive migration, encrypted `data`/`outcomes`; research V7)
plus existing `submitters.values`, `submission_events`, the verification field's `preferences` inside the template /
submission field snapshot (V12), ActiveStorage for passport files. Nothing in `submitters.preferences` (it is
serialised into every webhook).

**Testing**: rspec request + lib specs with WebMock-stubbed Azure (CI only — rspec cannot run on this Mac); eslint for
the component; live gates on staging and the production test template with specimen passports and real phones.

**Target Platform**: Docker image `ghcr.io/lucouto/docuseal-ccn:3.2.4-ccn.10` on Coolify; signers on iOS Safari / Android
Chrome primarily, desktop browsers secondarily.

**Project Type**: web application (Rails monolith + Vue signing form) plus n8n workflows

**Performance Goals**: answer on screen ≤ 15 s for 95 % of readings (SC-002); polling every 2 s; queue deadline 5 min, running deadline 45 s per attempt

**Constraints**: Constitution I (no edit on signing/result/audit code), III (upstream edits minimal and registered),
passport data never in logs or events, Azure key only in env, attempt cap, staging never e-mails

**Scale/Scope**: tens of registrants per week, ~100–300 in total for WYD 2027; 4 production templates + 1 test template

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-checked after Phase 1 design (below).*

| Principle | Assessment | Status |
|---|---|---|
| I. Legally signed documents first | `lib/submitters/*`, `lib/submissions/generate_*` untouched. The gate is upstream's own (`merge_default_values`); corrections are written to `submitter.values` around it; audit line is upstream's. Signer input bounded: file type/size/count, attempt cap, strings ≤ 200 chars from Azure, errors as translated 422. | PASS |
| II. Upstream is the contract | No change to documented operations. New endpoints under `/api/ccn/...`, documented in `docs/openapi-ccn.json`. `PUT /api/templates` gains template-level validation of the passport field through the existing fork hook. | PASS |
| III. Rebase-cheap | New files for everything except three upstream edits: `form.vue` (component branch + step order, ~20 lines), `config/routes.rb` (inside the existing `scope 'ccn'`), `app/models/submitter.rb` (one line `include Ccn::PassportPin`, V1). Fork-owned files extended: `Ccn::TemplatePreferences`, `Ccn::ManageWebhooks`. All listed in `CCN-CHANGES.md`. One additive migration (new table; the stock image still boots), no gem. | PASS |
| IV. Verified independently | Request + lib specs per task, CI green, diff-only reviewer subagent, staging gate script `staging-s5-check.sh`, production only on Luciano's confirmation, test template before 8–11. | PASS |
| V. Licence and attribution | Signing-page attribution untouched; source stays public. | PASS |

Operating constraints: staging never e-mails (support e-mails are sent by n8n from production only; staging uses a
request bin); secrets as `$VAR`.

## Project Structure

### Documentation (this feature)

```text
specs/004-passport-verification/
├── spec.md
├── plan.md              # this file
├── research.md          # R1–R15 decisions
├── data-model.md        # configuration, per-signer state, transitions
├── quickstart.md        # staging → test template → 8–11 validation
├── contracts/
│   ├── signer-api.md
│   ├── staff-api.md
│   └── webhook-ccn-passport-verification.md
├── checklists/requirements.md
└── tasks.md             # /speckit-tasks
```

### Source Code (repository root)

```text
lib/ccn/
├── passport_config.rb            # reads/validates the verification field's preferences['ccn_passport'] (data-model §1)
├── passport_reader.rb            # Azure analyze + poll, size handling (R5)
├── passport_comparison.rb        # port of WF2 "Passport check" + spec rules (R7)
├── passport_verification.rb      # state machine, uploads, decisions, staff validation, file purge (data-model §2)
├── passport_pin.rb               # Submitter concern: before_save restores pinned identity (data-model §3, V1)
└── template_preferences.rb       # (fork-owned) template-level validation of the passport field (after the fields update)
app/models/ccn/passport_verification_record.rb   # AR model for ccn_passport_verifications (encrypts data, outcomes)
app/models/submitter.rb           # UPSTREAM EDIT: one line include Ccn::PassportPin
db/migrate/2026xxxx_create_ccn_passport_verifications.rb   # additive
lib/ccn/manage_webhooks.rb        # (fork-owned) accept Ccn::WEBHOOK_EVENTS
app/jobs/ccn/
├── passport_read_job.rb          # reading in the background (R6)
├── passport_deadline_job.rb      # perform_in 45 s: settles a reading that did not finish (V10)
├── passport_purge_job.rb         # removes superseded attempt files after 7 days once delivered (V16)
└── send_passport_webhook_job.rb  # ccn.passport_verification through SendWebhookRequest (R8)
app/controllers/api/
├── ccn_passport_verifications_controller.rb          # signer endpoints (contracts/signer-api.md)
└── ccn_submitter_passport_verifications_controller.rb # staff endpoint (contracts/staff-api.md)
app/javascript/submission_form/
├── ccn_passport_step.vue         # capture, progress, comparison, accept/refuse, blocked messages, desktop QR
├── ccn_passport_i18n.js          # FR/EN texts
└── form.vue                      # UPSTREAM EDIT: render CcnPassportStep for ccn_method passport; step before signature
config/routes.rb                  # UPSTREAM EDIT (already touched): routes in scope 'ccn'
config/locales/ccn/*.yml          # server-side error messages FR/EN
docs/openapi-ccn.json             # new operations
spec/lib/ccn/passport_{reader,comparison,verification}_spec.rb
spec/requests/ccn_passport_verification_spec.rb
spec/fixtures/ccn_passport/*.json # anonymised Azure responses
CCN-CHANGES.md                    # register both upstream edits
```

Outside this repo:

```text
~/Projets_apps_github/DocuSeal (ops, private)
├── staging-s5-check.sh           # gate: API contract, completion refused, old submissions untouched, webhook shape
└── test-data/ (git-ignored)      # specimen passports
n8n: WF5 "Passport outcomes" (new) · WF1 resend path · WF2 skip-Azure + keep passport · WF2b Blocked + Needs review
Notion Registrations: Stage option "Blocked", checkbox "Passport validated by staff", "Passport check" option "Corrected" (approved 2026-11-28)
```

**Structure Decision**: fork-owned `lib/ccn` services + `Api::Ccn*` controllers + one new Vue component, following the
Stage 1–4 layout; n8n keeps every external write (Billetweb, Notion, Drive, e-mail, Slack).

## Work split (for /speckit-tasks)

1. **Server core** (lib + jobs + controllers + specs): comparison and reader first (pure, fixture-driven), then the
   state machine, then endpoints and webhook. Can run in parallel with 2 once contracts are fixed. Candidate for Codex
   (workspace-write in a worktree) with Claude reviewing, or the reverse.
2. **Signing-page component** + the `form.vue` edit + eslint.
3. **Ops**: Azure env on staging, test template, `staging-s5-check.sh`, specimens.
4. **n8n**: WF5, then WF2/WF2b/WF1 changes — each exported before editing, tested on the test template.
5. **Release**: tag `3.2.4-ccn.10`, staging gates, production deploy (Luciano's go), production test template, then
   8–11 (Luciano's go).

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| Rolling back the image while 8–11 carry the field: stock 3.2.4 or `ccn.9` would call eID Easy routes (404) and block every signer | Rollback procedure gains a step: remove the verification field and preference from 8–11 **before** rolling back; documented in the ops CLAUDE.md and the quickstart |
| Azure tier limits (4 MB / 2 pages on F0) | Downscale photos; refuse oversize HEIC/PDF with a clear message; check the tier on staging |
| Upstream rebases touching `form.vue` | Change confined to two guarded spots; listed in `CCN-CHANGES.md`; S1 gate re-run after each rebase |
| Signer accepts corrections from a misread passport | Only "clearly read" values are proposed (MRZ agreement or ≥ 0.85); other_person rule; staff still approve before accreditation (FR-032) |
| Webhook to n8n lost | Upstream retry policy (10 attempts); WF2 at completion still sees the Notion state; daily digest lists Blocked records |
| Personal data spread | Only settled files kept; passport values not in events or logs; Slack line carries no passport values |

## Post-design Constitution re-check

Design (after review round 1) adds three upstream edits, all listed, one additive migration, no gem; signing/result/audit code untouched; every
endpoint returns translated 422s. **PASS.**
