# LOOP-STATE — Stage 4 (specs/003-p1-features)

Read this first on every run. Task list: `specs/003-p1-features/tasks.md` (28 tasks, 8 phases, 3 review
gates). Constitution: `.specify/memory/constitution.md`. Operations cheat sheet: `~/Projets_apps_github/DocuSeal/CLAUDE.md`.

**Scope of this stage**: US1 reminders, US2 account logo, US3 editor/viewer roles, US4 bulk CSV list
(optional, P3). Ended at tag `3.2.4-ccn.5` on **staging**; promotion to production was Luciano's separate
decision and he took it the same day — **`3.2.4-ccn.5` is live on production since 2026-09-15**, see
*Promotion* at the foot of this file.

## How the work is verified here

- RSpec cannot run on this Mac: the app needs libvips, PostgreSQL and Redis, none of them installed, and
  installing them was judged out of scope. **rubocop, erb_lint and brakeman do run locally** and are run
  before every push; **rspec is verified on CI** (`gh run list -R lucouto/docuseal-ccn`), ~5 min per round.
- Per constitution IV: max 3 fix attempts per failing item, then it is marked blocked below.

## Phase status

| Phase | Tasks | Status |
|-------|-------|--------|
| 1 Setup | T001–T004 | **done** (`55c4cfd3`, verified against the tree on 2026-09-15) |
| 2 Reminders mailer + job (US1) | T005–T007 | **done** (`55c4cfd3`) |
| 3 Reminders API + UI (US1) | T008–T010 | **done** (`55c4cfd3`) |
| Review A | T011 | **done** — 5 findings, all fixed in `822e77bb`; brief + outcome in `REVIEW-A-BRIEF.md` |
| 4 Account logo (US2) | T012–T015 | **done** — CI round 1 found 2 spec failures (multipart), fixed |
| 5 Roles (US3) | T016–T018 | **done** — CI round 1 found 1 spec failure (a lazy `let`), fixed |
| Review B | T019 | **done** — 1 HIGH + 6 LOW; 4 fixed, 3 recorded, 1 needs Luciano (see `REVIEW-B-BRIEF.md`) |
| 6 Documentation | T020–T022 | **done** — CI green (543 examples) on `85213247` |
| 7 Bulk list (US4, optional) | T023–T024 | **done** — implemented: phases 1–6 were green and budget remained |
| Review C | T025 | **done** — 2 HIGH + 6 MEDIUM + 6 LOW; all fixed but one, recorded (see `REVIEW-C-BRIEF.md`) |
| 8 Gate + release | T026–T028 | **done** — `3.2.4-ccn.5` live on staging, all five gates PASS (see below) |

## Stage 4 gate results — `3.2.4-ccn.5` on staging, 2026-09-15

| Gate | Result |
|------|--------|
| `staging-s1-check.sh` (formulas, conditions, attribution) | PASS |
| `staging-s1-bounds-check.sh` (formula DoS bounds) | PASS |
| `staging-s2-check.sh` (the 8 ingestion operations) | 27 passed, 0 failed |
| `staging-s3-check.sh` (the admin API + MCP) | 42 passed, 0 failed |
| `staging-s4-check.sh` (reminders, logo, roles, last-admin) | 43 passed, 0 failed, 0 skipped |

Two bugs in the **gate script itself** were found by running it, both of which would have made it lie:

- `docker exec` starts in the image's WorkingDir (`/data/docuseal`), where there is no Gemfile, so every
  `rails runner` step failed — and they were classed as *skips*, so the script would have printed
  "0 failed" and exited 0 having checked almost nothing. It now passes `-w /app`, and an unreachable runner
  is a **failure**, not a skip.
- The last-admin assertion counted administrators **globally**. Staging carries a testing account beside the
  real one, each with a single admin, so a global count said "two administrators" and the script took the
  wrong branch. The guard itself was right all along — it is account-scoped, and refused to demote the last
  admin of account 1. The count is now scoped the same way.

## What the next run must know

- **tasks.md checkboxes were stale** through phase 3 (work landed without ticking them). They are now
  reconciled: T001–T011 ticked against the code, not against the checkbox.
- **Phase 4 decisions** (beyond what plan/research already fixed):
  - The magic-byte check reads the attachable with **no filename hint** (`Marcel::MimeType.for(io)`), so an
    SVG renamed `.png` and declared `image/png` is refused — verified: Marcel reads it as `application/xml`.
  - `Ccn::AccountLogo.email_host_configured?` gates the logo in e-mails: with no `APP_URL` env and no
    `app_url` EncryptedConfig row, `Docuseal.default_url_options` falls back to localhost, so the e-mail
    keeps the DocuSeal mark rather than shipping a broken image. The settings page says so
    (`ccn_logo_missing_app_url`).
  - `Ccn::AccountLogo.account_for(@submitter, @submission, @template)` resolves the account in the
    signer-facing views, whose controllers set different ivars (a Submitter on `/s/:slug`, a Submission or a
    Template on the start form and its variants).
  - Per research D8 the logo replaces only the **mark**; the "DocuSeal" wordmark next to it and the footer
    attribution are untouched, which is what keeps §7(b) structural rather than a thing to remember.
  - `Ccn::DocumentParams.file_from` was added for a payload with one named `file` key (`decode` grew an
    optional `param:` for the message; every existing call site is unchanged).
- **Phase 4, CI round 1** — two spec failures, both mine, both about multipart: `ApiPathConsiderJsonMiddleware`
  rewrites the content type of *every* `/api` request to `application/json` (bar four whitelisted suffixes),
  so a `-F file=@logo.png` can never reach an API controller as a file. The API takes base64/data URI/https
  URL only; the multipart branch was removed as dead code and the settings page (which is not under `/api`)
  got the upload request spec instead. **Generalizable: no `/api/...` endpoint in this fork can take a
  multipart upload.**
- **Phase 5 decisions**:
  - **A CanCan class-level check ignores a rule's conditions** (`matches_non_block_conditions` returns
    `@base_behavior` when the subject is a Class). Giving every role `can :manage, User, id: user.id` — which
    ProfileController's `authorize!(:manage, current_user)` requires — therefore made `can?(:manage, User)`
    true for editors and viewers, and `Api::CcnUsersController`/`Mcp::CcnManageUsersController` gated exactly
    on that: **an editor could have listed and invited users, including administrators.** Both now gate on
    `authorize!(:manage, current_account)` (an instance, so conditions are evaluated), matching what
    `CcnRemindersController` and `CcnAccountLogoController` already did. Both files are fork-owned (Stage 3),
    so this is not an upstream edit — but it *is* a deviation from FR-008's "without controller changes", and
    it is the first thing Review B should look at. Every other admin endpoint was checked and is safe:
    webhooks and account configs have no rule at all for these roles, and `template_folders` is
    editor-by-design.
  - **`/api/ccn/template_folders` refuses a viewer even on GET**, because the namespace asks for `manage` in
    one before_action. contracts/README.md says "viewer 200 on GET"; FR-008 says the 403s must come from the
    existing authorize! calls. Resolved in favour of FR-008 — to be noted on the operation in T020 rather
    than worked around with a second authorize! call.
  - **The last-admin guard is only reachable from someone else's hands**: both the UI and `Ccn::ManageUsers`
    refuse a self role/archive change first, so the case the guard actually prevents is the *integration*
    account (automation) archiving or demoting the last human administrator. That is what the request spec
    exercises, alongside the one reachable UI path (`PUT /users/:id` with `archived_at` on oneself, which
    upstream does not strip) and `DELETE /users/:id`, which archives with `update!` and would be a 500
    without `Ccn::UsersControllerGuard`.
- **Review B's HIGH is the one to remember**: `f.select` built from a block never marks an option `selected`
  (`options_for_select` returns a String container untouched). Enabling the editor/viewer options turned a
  latent bug into a live privilege escalation — the Edit-user form always showed *Admin*, and the form
  permits `role`. Any other `f.select … do` in this fork deserves the same look.
- **Phase 7 decisions**:
  - The rows travel from the preview to the send in a **signed payload** (`ApplicationRecord.signed_id_verifier`,
    1 hour, its own purpose, template id inside), not a re-upload and not a session: what is confirmed is
    what was previewed, and it cannot be edited on the way. A payload signed for another template is refused.
  - A row's address is validated with the rule `Params::BaseValidator` applies on the API (typo correction
    included), so a row the list accepts is one `POST /api/submissions` would have accepted.
  - The preview is keyed by the **raw header**, not by the normalized column name: with two roles both
    columns are called `email` and one would otherwise overwrite the other.
  - A column naming nothing is dropped rather than refused, and the preview shows only the columns that were
    understood — a misspelt header is then visible as a missing column instead of silently ignored.
- **Review C's two HIGH findings are the ones to remember**, both in the bulk list and both about trusting a
  file: an `.xlsx` is a zip, so an upload cap says nothing about what a parser will build in memory (row XML
  deflates at better than 200:1 — a 0.1 MB file declaring 68 MB was measured here); and a feature that
  creates submissions must take `submitters_order` from the template, because `random` on a sequential
  template invites the counter-signatory before the first party has signed.
- **What Excel actually writes** (found by Review C, worth keeping): "CSV UTF-8" starts with a byte-order
  mark, a French Windows exports `;` rather than `,`, and plain "CSV" on Windows is cp1252. All three used to
  fail or mangle names here. `Ccn::SubmissionsLists.decode_text`/`delimiter_of` handle them.
- **Needs validation (Luciano)**:
  - **The S4 gate cannot be closed in full on staging.** `FORK-PLAN.md` §10 asks for "one real reminder in
    Luciano's mailbox from staging", and the constitution forbids exactly that ("staging never e-mails";
    `staging-compose.yml` deliberately declares no `SMTP_*`). `spec.md` anticipated the clash — SC-002 defers
    the real delivery to "after promotion to production, or on staging if Luciano configures SMTP to his own
    mailbox". Everything else in the S4 gate runs; the delivered e-mail is covered by the mailer spec only.
    Luciano's call: point staging SMTP at his own mailbox for one run, or accept the deferral to promotion.
  - US4's *visual* flow (the Upload list tab, the preview page) has request-spec coverage end to end but has
    never been opened in a browser — no way to run the app on this machine. Worth one manual pass on staging.
- **Settled by Luciano (2026-09-15)**:
  - **The start form is fine as it is.** He looked at `/d/:slug` with the CCN logo in place and approved
    keeping upstream's `<h1 class="text-5xl">DocuSeal</h1>` beside it — research D8 stands, the logo replaces
    the mark and not the wordmark. Do not "fix" this later.
  - **The CCN logo stays on staging.** `ccn-logo-fr-noir-1200.png` from the charte graphique skill (black
    version, because the signing page is off-white) is uploaded on the staging account. The S4 gate still
    passes with it: it snapshots an existing logo, uploads its own, and restores the original at the end.
  - Worth knowing when the same question comes up: the account logo never appears on the app's own pages —
    the dashboard at `/` keeps the DocuSeal mark by design (spec.md US2 scenario 5). It shows on `/s/:slug`,
    `/d/:slug` and in e-mails, and nowhere else.
- **Blocked**: nothing.

## Promotion — `3.2.4-ccn.5` on production, 2026-09-15

Luciano said "deploy to production" after reviewing the staging gate results. Procedure as recorded in
`~/Projets_apps_github/DocuSeal/CLAUDE.md`: `prod-preflight.sh` → `prod-deploy-compose.sh prod-compose.yml`
→ `prod-gates.sh`. Full entry: `PLAN.md` §8 row K.

| | |
|---|---|
| Backups taken first | `pre-promo-docuseal-2026-09-15T124719Z.dump` (45 tables) + `…-data-…tgz` (2.8 MB) on the VM |
| Compose change | one line — the image tag. Nothing else touched |
| Gates | D1–D5 + fork smoke **ALL PASS**; `/version` → `3.2.4-ccn.5` |
| Rollback | still one command, still clean — re-verified `db/` is untouched by `.4..5` and by `3.2.4..ccn` |

Two things worth carrying forward:

- **Reminders are dormant on production, and that was verified rather than assumed.** `/api/ccn/reminders/due`
  answers 200 there now (it 404'd on `.4`), so the old "404 proves it is off" check no longer means anything.
  What proves it is off: `CCN_REMINDERS_ENABLED` is `nil` and `Sidekiq::Cron::Job.all` is **empty** on the box.
  Setting that flag is what starts automated mail to real signers — an explicit decision, never a side effect.
- **`prod-gates.sh` D3 was wrong and is now fixed.** It read Coolify's service status once, straight after the
  deploy, and got a stale `"exited"` while the app was already serving 200s on the new tag — i.e. it advised
  rolling back a healthy production service. It now retries for two minutes before calling it a failure.

Still owed by hand, none of them automatable: D6 admin login, D7 one real signature request end to end, and
the one real reminder in a mailbox that staging could never deliver.

## Post-release defect — the reminder sweep was never scheduled (found 2026-09-15, fixed in `3.2.4-ccn.6`)

Turning reminders on in production exposed a defect that had shipped in `.5` and had been sitting unnoticed on
staging for a day: **`config/initializers/zz_ccn_reminders.rb` guarded the registration with
`Sidekiq.server?`**, which reads `defined?(Sidekiq::CLI)`. This image never loads the CLI — Sidekiq runs
**embedded inside Puma** (`lib/puma/plugin/sidekiq_embed.rb` → `Sidekiq.configure_embed`; `ps` in the
container shows puma and nothing else). So the guard was false in every process and the schedule was
installed nowhere. Evidence, not inference: with `CCN_REMINDERS_ENABLED=true` on staging since the day
before, `Sidekiq::Cron::Job.all` read from Redis was `[]`.

The sweep therefore only ever ran when someone called `POST /api/ccn/reminders/run` by hand — which is
exactly what the S4 gate does, which is why the gate passed. **A green gate on the endpoints said nothing
about the scheduler**, and nothing else was checking it.

Fixed by registering through `Sidekiq.configure_server` + `config.on(:startup)`. That seam works in both
deployment shapes because **Sidekiq 8 records every `configure_server` block in `@config_blocks` and replays
them inside `configure_embed`** (read it in the gem: `sidekiq.rb:109`), and `:startup` is fired by the puma
plugin after it has waited for Redis — which an `after_initialize` at Rails boot could not promise.
`spec/jobs/ccn_send_submitter_reminders_job_scheduling_spec.rb` covers it with `Sidekiq.server?` stubbed
**false**, the condition `.5` got wrong.

Worth generalising: **sidekiq-cron's own poller survives embedded mode for the same reason** — the gem does
its `Sidekiq::Launcher.prepend` inside a `configure_server` block, which gets replayed too. So the poller was
always there; only the job was missing.

## Post-release defect 2 — reminders chased a viewer (found 2026-09-15 by Luciano, fixed in `3.2.4-ccn.6`)

Turning reminders on meant looking at who production would actually mail, and the single pending recipient
there turned out to be **in copy, not a signatory**: no field of her own on a letter both signatories had
already signed. Luciano caught it ("not a signer, but a viewer only, nothing to remind of").

The due rule skipped completed, declined, bounced, opted-out, archived and expired — but never asked whether
the person had anything to do. **A viewer never reaches `completed_at`, because there is nothing to
complete**, so they would have been chased at every stage for ever.

Upstream already models exactly this and uses the same word: `Submissions::CreateFromSubmitters
#assign_submitters_is_viewer` writes `is_viewer` onto any `template_submitters` entry that owns no field, and
`Submitter#viewer?` reads it (it was already `true` on the production record). `Ccn::Reminders.due_row` now
returns on `nothing_to_sign?`, which checks that flag first and falls back to counting the submitter's fields
for submissions created before the flag existed.

Two things this exposed beyond the rule itself:

- **The spec helper was building unrealistic records.** `submitter_sent` gave each submitter a random uuid,
  matching no `template_submitters` entry and therefore no field — which is not how DocuSeal builds them (see
  the `:with_submitters` trait). Every reminder example had been asserting against a shape that cannot occur.
  It now takes the submission's own uuid, and `viewer_sent` covers the new case flagged and unflagged.
- **The S4 gate now creates a viewer** and asserts it is never listed as due, next to the new sidekiq-cron
  assertion. The two ways this feature can quietly misbehave — mailing the wrong person, or scheduling
  nobody at all — are now both gated.

## Released — `3.2.4-ccn.6`, staging and production, 2026-09-15

Both defects above shipped in `3.2.4-ccn.6` on Luciano's instruction ("as soon as CI is green, proceed to
staging then production"). CI needed two rounds: the viewer guard failed three reminder specs that were
building submitters with a random uuid — a shape DocuSeal cannot produce, since a submitter's uuid is always
one of the submission's `template_submitters`. They now take the real uuid, which makes them test a record
that can exist.

| | staging | production |
|---|---|---|
| version | `3.2.4-ccn.6` | `3.2.4-ccn.6` |
| sweep registered in Redis | ✅ `ccn_send_submitter_reminders`, `*/15 * * * *` | ✅ same |
| gates | S1 PASS · S1-bounds PASS · S2 27/0 · S3 42/0 · **S4 46/0** | D1–D5 + fork smoke ALL PASS |

Production also has the **CCN logo** attached and the schedule set to **24 h / 3 days / 7 days**.

Consequence worth knowing: **production currently has nobody to remind.** Submission 4 is fully signed bar
the viewer, and the only other pending submitter is declined and archived. Switching the schedule on is a
no-op today, which is correct — and it means the "one real reminder in a mailbox" item stays open until a
genuine unsigned document is outstanding.

## Released — `3.2.4-ccn.7`, staging and production, 2026-10-10

Footers shortened on Luciano's request (commit `9d741e70`). E-mails: upstream's `---` + "Sent using DocuSeal
open-source software." became one line, "Powered by DocuSeal" (linked). Pages: "Powered by DocuSeal · Source".
Signing form's completed screen: "Powered by DocuSeal". Luciano asked for "Powered by DocuSeal" alone on the
pages too; the source link stays, shortened to "Source", because AGPL §13 requires offering the source of a
modified, network-served program. The §7(b) attribution term covers interactive UIs, which an e-mail is
arguably not; the e-mail line keeps the DocuSeal link anyway.

`staging-s4-check.sh` (ops repo) asserted the words "open source" in the footer; it now asserts the
`>DocuSeal</a>` link instead. The rspec attribution specs only check the URLs and needed no change.

| | staging | production |
|---|---|---|
| version | `3.2.4-ccn.7` | `3.2.4-ccn.7` |
| gates | S1 PASS · S1-bounds PASS · S2 27/0 · S3 42/0 · S4 46/0 | D1–D5 + fork smoke + sweep ALL PASS |
| pre-promotion backup | — | `/var/backups/docuseal/pre-promo-docuseal{,-data}-2026-10-10T134826Z.*` |

Verified by hand: a test mail from production (`prod-test-mail.sh` in the ops repo, now `lucouto/docuseal-ops`,
private) reached Luciano's Inbox with the CCN logo and the one-line footer rendered as a link.

## Released — `3.2.4-ccn.8`, staging and production, 2026-10-13

New template preference `documents_copy_email_attach_files` (commit `70ba045b`). `false` keeps the files a signer
uploaded in `file` fields out of *their* documents-copy e-mail; the signed PDF and audit log stay attached, the
team's completed notification is untouched, an absent key = upstream behaviour. Asked for the WYD 2027 passport
photo (templates 8–11). The pre-existing `documents_copy_email_attach_documents: false` dropped the signed PDF too.

| | staging | production |
|---|---|---|
| version | `3.2.4-ccn.8` | `3.2.4-ccn.8` |
| gates | S1 PASS · S1-bounds PASS · S2 27/0 · S3 42/0 · S4 46/0 | D1–D5 + fork smoke + sweep ALL PASS |
| pre-promotion backup | — | `/var/backups/docuseal/pre-promo-docuseal{,-data}-2026-10-13T144323Z.*` |

CI: 595 examples, 0 failures (591 before; +3 mailer, +1 request). Staging has no completed submission with an
upload, so the mail was checked with `rails runner` on a submitter given a fake `file` field + attachment inside a
rolled-back transaction: copy without the key = PDF + audit + file; with `false` = PDF + audit; team mail = all three.
Production: `PUT /api/templates/{8,9,10,11}` `preferences{documents_copy_email_attach_files:false}`; a full GET diff
before/after shows that one key added and nothing else (custom subjects/bodies intact).
Verified 2026-10-13: Luciano signed a WYD template on production — his copy e-mail had the signed PDF + audit log,
no passport photo; n8n WF2 execution 512307 succeeded and uploaded the passport to Drive (it reads the file from the
webhook, not the e-mail).

## Released — `3.2.4-ccn.9`, staging and production, 2026-10-27

Per-template sender (commits after `06f04fd5`): template preference `ccn_from_email` → From of every e-mail about
that template's submissions (invitation, reminder, copy, completed, declined) and their default Reply-To (account
config reply_to and submitter reply_to still win; upstream fell back to the request's creator). Domains limited by
env `CCN_SMTP_FROM_DOMAINS=cheminneuf.community,wyd2027.org` (both Brevo-authenticated, DKIM + SPF). The mailer
hands the address to `ActionMailerConfigsInterceptor` in an `X-CCN-From` header, which the interceptor always
strips; it would otherwise overwrite the From with `SMTP_FROM`. Without the preference: `SMTP_FROM`
(`docuseal@cheminneuf.community`, display name = requester), unchanged. API/MCP only, no UI field.

| | staging | production |
|---|---|---|
| version | `3.2.4-ccn.9` | `3.2.4-ccn.9` |
| gates | S1 PASS · S1-bounds PASS · S2 27/0 · S3 42/0 · S4 46/0 | D1–D5 + fork smoke + sweep ALL PASS |
| pre-promotion backup | — | `/var/backups/docuseal/pre-promo-docuseal{,-data}-2026-10-27T181407Z.*` |

CI 607/0 (+12). The first CI run caught a real bug: `Mail::Address.new` silently kept the first of a list, so
`normalize` now requires `Mail::AddressList` to hold exactly one address. Staging: `rails runner` with the env-SMTP
branch forced in-process → with sender `From=JMJ 2027 <contact@wyd2027.org>`, Reply-To the same, header stripped;
without, unchanged. Production: templates 8–9 `"JMJ 2027" <contact@wyd2027.org>`, 10–11 `"WYD 2027" <contact@wyd2027.org>`;
GET diff before/after = that one key. Verified 2026-10-27: test submission 18 (template 8, to Luciano) → invitation arrived in his Inbox from
"JMJ 2027" <contact@wyd2027.org>, Reply goes to contact@. It arrived twice: the API send at 18:21 UTC plus a
diagnostic re-send through `rails runner` with `raise_delivery_errors = true` (accepted by SMTP). Lesson: Brevo's
`/smtp/statistics/events` and `/smtp/emails` listed **neither** message although both were delivered — for this
sender an empty Brevo log is not evidence of non-delivery; the inbox is. DocuSeal's `send_email` event only proves
the hand-off (`raise_delivery_errors` is false in production, so an SMTP refusal would also look "sent").

## In progress — 004 passport verification (branch `wip/004-passport`, not on `ccn`, not deployed)

Spec-Kit artefacts in `specs/004-passport-verification/` (spec, plan, research with two Codex review rounds V1–V24 /
W1–W20, data model, contracts, quickstart, 63 tasks). First slice implemented 2026-11-28: server side (encrypted
`ccn_passport_verifications` table — first fork migration, additive; state machine; pin; reading / deadline / re-pin /
purge jobs; `ccn.passport_verification` webhook; signer + admin-only staff endpoints; upload size limit middleware),
`CcnPassportStep` + `form.vue` step order, reader + comparison (Codex, reviewed and corrected). 26/63 tasks done.

CI on `wip/004-passport`: run 46177841019 green (687 examples) after two fix rounds — record attributes declared
after `serialize` became strings; decision specs posted form data where `/api` is JSON-only. CI change: the Brakeman
job pinned to `ubuntu-24.04` (`ubuntu-latest` is 26.04 since Nov 2026 and has no `liblept5`) — this also affects
`ccn`, which will fail Brakeman on its next push until this lands.

Review A done (fresh Claude subagent — Codex's attempt was refused by OpenAI's cyber filter): 9 findings fixed (staff
validation idempotent + origin bound, template guard on every save, final delivery states, HEIC/PDF byte limit at
upload, abandoned attempts, blank pins, contracts aligned). Specs T018/T021/T023/T033 added. CI run 46180031748 green
(696 examples).

Next: merge to `ccn` (needs Luciano's OK) → tag
`3.2.4-ccn.10-rc.1` → staging (needs `CCN_AZURE_DI_*` set by Luciano on the staging service) → test template.
Production and templates 8–11 only on Luciano's explicit go. Notion schema change approved (Blocked, Passport
validated by staff, Corrected, Blocked submitter, Replacement submission) — not applied yet (T048).
Gotcha: `git push` from Claude Code was blocked by the auto-mode classifier until Luciano asked for it explicitly.

2026-11-28 (later): merged to `ccn` (fast-forward), tag `3.2.4-ccn.10-rc.1`, image built, **staging on
3.2.4-ccn.10-rc.1**, migration applied, `staging-s5-check.sh` **15/15** (test template 122 rebuilt from production
template 10 — staging predates the WYD templates). Without the Azure key the reading settles as a non-counted service
failure, as designed. Notion schema change applied. Still owed: `CCN_AZURE_DI_*` on staging (Luciano, Coolify env
panel — the compose already references them), specimen passports + real-phone runs S1–S8, WF5 (being built
unpublished), WF1/WF2/WF2b changes, Review C, then production test template.
WF5 built unpublished (n8n m1sqFgH3AOsAMd2e, webhook path wyd2027-passport-outcome; its shared secret lives only in its first Code node). Staging must NOT post to it: it writes production Notion, Drive, Brevo and Slack.

Staging real-device runs (Luciano, 2026-11-28, iPhone Safari + desktop Safari, his own passport, Azure S0 live):
specimen-prefilled form → blocked `other_person` (correct); blank-identity form → `differs` → corrections accepted →
signed and completed (values, passport file, signature, PDF present); camera opens from "Take a photo"; reading wait
reasonable; messages clear. Found and fixed: blank form values counted towards `other_person` (rc.2); the desktop page
did not follow when the person continued on the phone through the QR code (desktop now polls every 5 s; rc.3).
A blurred photo is hard to produce on an iPhone (autofocus) — use a non-passport document or hide the MRZ instead.
Android not tested yet.

2026-11-28/29 — 005 live viewfinder on staging, rc.4 → rc.7 (iPhone Safari, Luciano's passport, debug overlay
`?ccn_debug=1` read from his screen recordings):
- rc.3: auto-capture fired only after ~40 s; the "move closer" hint was shown even when the page filled the frame.
- rc.4 (OCR never starved, prepared band, likely-passport acceptance, debug overlay): capture worked after 8 reads.
- rc.5 (passport outline overlay): the outline filled the frame, the person lined the page up edge to edge, the second
  MRZ line sat on the frame's edge — no capture.
- rc.6: outline inset with a margin, OCR band runs past the frame's edges, whole-frame read dropped (up to 9 s), warm-up
  recognition on a blank image (first read was 15 s). Still no capture: a dropped character in the document number
  shifted every TD3 position.
- rc.7: likely check finds the nationality/birth/sex/expiry block wherever it sits and ignores nationality and sex
  characters (OCR read "M" as "H" every time, "BRA" as "3RA"/"BIA"); two reads must agree on birth+expiry dates.
  **Result: captured after 4 reads, ~0.5 s per read, strict TD3 valid.** Staging S5 gate 15/15 on every rc.
Still owed for 005: run without the debug overlay, Android, desktop webcam; then the 004 production path (Luciano's go).
Commit 3623f46f's message wrongly claims a 45→44 pattern fix (the 45 was my own intermediate error, never pushed).
- rc.8: phone = scan + choose a file (separate "Take a photo" removed); computer = choose a file + QR, no webcam scan.
- rc.9: computer layout = two cards (mock-up A: "With my phone" recommended + QR, "From this computer" + file); the QR
  carries `ccn_scan=1` and the phone opens straight into the live scan (confirmed on iPhone 2026-11-29). Physical
  passport: captured after 14 reads, all check digits valid. A passport image shown on a screen does not auto-capture
  (moiré garbles the expiry) — accepted: such a person uses "From this computer"; manual capture remains.
- rc.10: automatic capture sent at once (no Send button; manual capture and debug keep the preview). Luciano
  2026-11-29: QR → phone scan → auto-send → Mac follows, and upload from the Mac, all working. Staging = rc.10.
  Owed: Android; then the 004/005 production path on his go.
- Android (Chrome) on rc.10, 2026-11-29: live scan and file upload working (Luciano). 005 device runs complete.

2026-11-29 — production: `3.2.4-ccn.10` then `3.2.4-ccn.11` live (gates all pass). Production test template 14
(folder "WYD 2027 — TEST", `test:true`). WF5 (n8n m1sqFgH3AOsAMd2e) **published**; production DocuSeal webhook id 2 →
WF5 for `ccn.passport_verification` only (secret header X-WYD-Passport-Secret; probe without it → 401). Notion test record
"TEST — Passeport, ne pas traiter" (Billetweb ID TEST-PASSPORT-2, WhatsApp opt-out) — delete after the n8n tests.
T050 runs on template 14 (Luciano's iPhone): A blocked other_person → Drive folder + photo, Notion Stage Blocked +
Blocked submitter 96 + Passport fix, Brevo e-mail to contact@ delivered (message id), Slack line in #registrations;
B corrected → Notion Corrected + Name from the passport + "DRY RUN Billetweb" JSON in Notes, form signed, WF2 ignored it
(template not 8–11). Note: the test Order ID "TEST" is not numeric, so the dry-run JSON shows `"id": null` (real Order
IDs are numbers). Next: WF2b/WF1/WF2 drafts (T052–T054), unpublished until Luciano's go.
- WF2b/WF1/WF2 drafts (T052–T054, built by a subagent, histories checked) **published 2026-11-29** on Luciano's go.
  Production test on the Notion test record + template 14, all passed: (1) refuse corrections → WF5 Blocked + e-mail at
  contact@ (received) + Slack; (2) Needs review → WF2b staff path → Resend + validated (Billetweb dry run); (3) WF1 sent
  the corrected form (submission 98) with the passport step already validated, invitation received; (4) signed → WF2
  via the DocuSeal staff GET (no Azure) → Filed / Match "validated by staff", PDF in Drive; (5) Approve → Accredited
  with "DRY RUN" accreditation request in Notes. Also passed: corrected+signed → WF2 Filed/Corrected; Needs review on
  Filed with nothing to fix → To check. Cosmetic left: WF2 says "⚠️ no passport photo" on a staff-validated form.
  Pending: `3.2.4-ccn.12` (phone follows a computer signature), test record clean-up, templates 8–11 (T057+).
- Test clean-up 2026-11-29 (Luciano's request): production test submissions 92, 94, 95, 96, 98 archived (97 already
  archived by WF1); 64 staging submissions on test template 122 archived; Notion test record "TEST — Passeport, ne pas
  traiter" moved to Trash; local worktrees wt-005/wt-006 removed. Kept: production test template 14 and staging test
  template 122 (S5 gate). Not done by Claude: the Drive test folder (now "COUTO_FERREIRA_LEITE_Luciano", id
  1xicdfesK-_Asi7c2R9VWeYhrGs0nL0BC) — the Drive connector may not trash it; Luciano deletes it by hand. Slack test lines
  left in #registrations.
- **2026-11-29 — templates 8–11 switched on** (Luciano's go): PUT of the full field list adds the passport verification
  field (8/10 min_expiry 2028-02-10, 9/11 2028-02-08, test:false, max birth 2008-12-31, fail 3, attempts 10; FR mapping
  on 8–9, EN on 10–11) and makes the passport photo read-only. Verified diff per template: +1 field, passport photo
  changed, nothing else (documents differ only by signed URLs). Before/after/payloads in the ops repo
  (templates-before-004/, templates-planned-004/, templates-after-004/). The 4 pending forms (3 on 8, 1 on 11) keep the
  old flow (snapshots; staff GET on one → 422 invalid_field). Next: watch the first real signatures (Notion, Drive,
  Billetweb); after a week, check every completed 8–11 submission created after the switch has complete_verification.
