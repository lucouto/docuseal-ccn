# Research — 004 passport verification

Code references are to the `ccn` branch at `3.2.4-ccn.9`. Each entry: decision, rationale, alternatives.

## R1 — Where the gate lives: upstream's `verification` field type

**Decision**: implement the passport step as upstream's `verification` field type with field preference
`ccn_method: "passport"`; the fork supplies the server side that the open-source build lacks.

**Rationale** (verified in code):
- `lib/submitters/submit_values.rb:187` (`merge_default_values`): when a required `verification` field has no
  `complete_verification` submission event, completion raises `ValidationError 'ID Not Verified'` (→ 422). The check
  runs while building default values, before `submitter.values` are merged, so a value posted by the browser cannot
  bypass it. Called at completion (`submit_values.rb:81`).
- `app/models/submission_event.rb:58–59` already has `start_verification` / `complete_verification`: no migration.
- `lib/submissions/generate_audit_trail.rb:268` prints "Identity verification: Verified" when `complete_verification`
  exists: FR-004 without touching audit-trail code (Constitution I).
- `form.vue:597` hides the Next button on a `verification` step until it reports success; `form.vue:1670` calls the
  step component's `submit()` and waits for its promise.
- The open-source client (`verification_step.vue`) calls `/api/identity_verification` (eID Easy, Pro); those routes do
  not exist here, so the fork renders its own component for `ccn_method: passport` and leaves upstream's untouched.

**Alternatives**: a separate gateway app in front of DocuSeal (rejected: it would create submissions itself, replacing
WF1's creation + e-mail + reminders, and add a service to run); a plain `file` field plus a custom check (rejected: no
server-side completion gate without editing `lib/submitters/*`).

## R2 — Step order

**Decision**: edit `form.vue` `stepFields` so that a `verification` field with `ccn_method: passport` is inserted before
the first step containing a `signature` (or `initials`) field instead of being pushed last (`form.vue:1259`). Other
verification fields keep upstream order.

**Rationale**: upstream always appends the verification step at the end; FR-002 needs it before the signature. A
~10-line, guarded change; recorded in `CCN-CHANGES.md`.

**Alternatives**: rely on the server gate only and leave the step last (rejected: the signer would sign before seeing
corrections).

## R3 — Where corrections are written

**Decision**: write corrected values straight into `submitter.values[field_uuid]` from the server's stored reading,
inside `submitter.with_lock`, never through `Submitters::SubmitValues`.

**Rationale**: API pre-fill puts values in the submission's copy of the fields as `default_value`
(`lib/submissions/create_from_submitters.rb:326–342`); `merge_default_values` returns
`default_values.merge(submitter.values)`, so a value in `submitter.values` wins over the pre-fill at completion and in the
result PDF. The identity fields are read-only and `SubmitValues#validate_value!` rejects browser writes to them
(`submit_values.rb:628`): the correction path must be server-side anyway, which is also FR-016's integrity rule.
`lib/submitters/*` stays unmodified (Constitution I).

## R4 — Verification state storage, no migration

**Decision**: per-signer state in `submitter.preferences['ccn_passport']` (JSON text column, exists); one
`start_verification` event per reading attempt (data: attempt number, outcome — no passport values); one
`complete_verification` event on success (data: `method` = `passport` | `staff`, `corrected_fields`, `validated_by`).

**Rationale**: `submitters.preferences` is a `text` JSON column already used for per-signer flags; events give the
audit trail and history for free. Passport values read are personal data and stay in the state hash, not in events.

**Alternatives**: a new table (rejected: Constitution III, additive migration not needed).

## R5 — Reading the passport: Azure Document Intelligence from Ruby

**Decision**: `Ccn::PassportReader` calls `POST {CCN_AZURE_DI_ENDPOINT}/documentintelligence/documentModels/prebuilt-idDocument:analyze?api-version=2024-11-30`
with the file bytes (`Content-Type` = file type) and header `Ocp-Apim-Subscription-Key: $CCN_AZURE_DI_KEY`, then polls
the `operation-location` URL (every 1.5 s, at most 20 s). Faraday (already in `Gemfile`). Same resource and model as
WF2 , so behaviour matches what has been observed on real passports.

**Rationale**: no new gem; bytes rather than `urlSource` so the file never needs a public URL.

**To verify on staging (task, not a blocker)**: the resource's pricing tier. F0 limits a request to 4 MB and reads the
first 2 pages; S0 allows 500 MB. Rule: if a photo exceeds `CCN_PASSPORT_MAX_AZURE_BYTES` (default 4 MB), downscale
JPEG/PNG to a 2400 px long edge with `ruby-vips` (in the image); HEIC/PDF above the limit are refused with a
"file too large" message. Azure accepts HEIF directly, so HEIC under the limit is sent as is (no server decoding).

## R6 — Synchronous call or job

**Decision**: a Sidekiq job (`Ccn::PassportReadJob`, queue `default`) does the reading; the browser polls
`GET …/passport_verification` every 2 s. A reading still running after 30 s is marked `service_unavailable`.

**Rationale**: does not hold a Puma thread for up to 20 s; survives the signer closing the tab; the embedded Sidekiq
already runs in production (reminders cron). Volume is tens of readings a day.

## R7 — Comparison rules

**Decision**: port WF2's "Passport check" node to `Ccn::PassportComparison` (Ruby, unit-tested with fixtures taken
from anonymised Azure responses): MRZ preferred, visual-zone spelling kept when both agree; "clearly read" = MRZ and
visual zone agree, or confidence ≥ 0.85; floor 0.5; normalisation (NFD, strip accents, upper case, non-alphanumerics
→ space); given names comma-separated → spaces; surname "incomplete" (form tokens ⊂ passport tokens) proposed as a
correction. Plus the spec's rules: nationality display-only (FR-011); surname **and** birth date differ → blocked
`other_person` (FR-018); expiry < template's `min_expiry`, birth date > `max_birth_date` → blocked (FR-019).

**Rationale**: those thresholds were tuned in production (e.g. a correct first name read at 0.481 with MRZ agreement).

## R8 — Telling n8n: a fork webhook event

**Decision**: new event type `ccn.passport_verification`, sent by `Ccn::SendPassportWebhookJob` to the account's
webhook URLs whose `events` include it, through upstream's `SendWebhookRequest.call` (reused unchanged: same JSON body
shape, secret headers, HMAC signature, retries, webhook event log). `Ccn::ManageWebhooks#validated_events` accepts
`WebhookUrl::EVENTS + Ccn::WEBHOOK_EVENTS`. One event per outcome (contract: `contracts/webhook-ccn-passport-verification.md`).

**Rationale**: no upstream file edited (`lib/webhook_urls.rb` and `WebhookUrl::EVENTS` stay as they are); n8n already
consumes DocuSeal webhooks with a secret header.

**Caveat**: saving that webhook URL from DocuSeal's settings page could drop the unknown event; manage it through
`/api/ccn/webhooks` only (noted in the quickstart).

## R9 — Who sends the support message, Billetweb and Notion writes

**Decision**: a new n8n workflow **WF5 "Passport outcomes"** receives `ccn.passport_verification`: files the passport
in Drive, updates Notion, writes Billetweb (accepted corrections; dry run for test templates), and sends the support
e-mail through the existing n8n Brevo credential (sender `contact@wyd2027.org`, domain already authenticated
in Brevo) plus the Slack line in #registrations (the existing Slack credential). DocuSeal sends no support e-mail.

**Rationale**: n8n holds the Billetweb, Notion, Drive, Brevo and Slack credentials and the Notion record URL the
message must contain; doing it in order (Drive → Notion → e-mail/Slack) satisfies FR-028.

## R10 — Staff validation after "Needs review"

**Decision**: staff API `POST /api/ccn/submitters/:id/passport_verification` (admin token) with
`{ "status": "staff_validated", "validated_by": "<name>", "note": "…" }` records `complete_verification`
(`method: staff`). WF1's resend path, when the Notion record carries "Passport validated by staff", creates the new
submission with `send_email: false`, calls that endpoint, then sends the invitation (`PUT /api/submitters/:id`
`send_email: true`) — so the person can never open the form before it is marked.

**Rationale**: no change to upstream submission creation; staff identity is recorded in the event data and the audit
trail shows the verification (FR-029–FR-031). A signer cannot reach this endpoint (admin token only).

## R11 — Passport file kept on the submission

**Decision**: keep the template's existing `Passport photo` file field, made read-only (hidden from steps); the server
sets its value to the attachment UUID(s) of the attempt that settled the outcome. Attachments of superseded attempts
are purged (FR-009). WF2 keeps reading `values['Passport photo']` from `form.completed`.

**Rationale**: WF2 and the Drive filing need no change for the file itself; the PDF keeps its current page-3 area.

## R12 — Front-end component and texts

**Decision**: new `app/javascript/submission_form/ccn_passport_step.vue` with its own FR/EN dictionary
(`ccn_passport_i18n.js`), not edits to upstream `i18n.js`. Capture: `<input type="file" accept="image/*,application/pdf">`
plus a second button with `capture="environment"` on touch devices; desktop shows the QR code of the current URL
(`qr-creator` is already a JS dependency in `package.json`; `rqrcode` on the Ruby side). After an
accepted correction the component reloads the page so read-only values and the document preview show the passport
values; the form resumes at the next step.

## R13 — Configuration per template

**Decision**: template preference `ccn_passport` (through the fork's `Ccn::TemplatePreferences`, so
`PUT /api/templates/{id}` and MCP `set_template_preferences` accept it): `fields` map (surname, first_names,
birth_date, passport_number, expiry, nationality, passport_file → field names), `min_expiry`, `max_birth_date`,
`fail_threshold` (3), `max_attempts` (10), `test` (boolean: n8n dry run). Secrets only in env:
`CCN_AZURE_DI_ENDPOINT`, `CCN_AZURE_DI_KEY`, `CCN_PASSPORT_MAX_AZURE_BYTES`.

## R14 — Test data

**Decision**: automated specs use recorded, anonymised Azure JSON responses (WebMock); live tests on staging and the
production test template use government **specimen** passports (published sample documents), never a registrant's
passport. Luciano's own passport may be used once for the final real-phone check, at his choice.

## R15 — Notion "Blocked" state

**Approved by Luciano 2026-11-28**: add a Stage option **Blocked** (distinct from "To check", which WF2b sets after a
"Needs review" with nothing to correct automatically), a checkbox **Passport validated by staff** and an option
**Corrected** on the select "Passport check". WF2b also picks up `Stage = Blocked` + `Decision = Needs review`.

---

# Review round 1 — Codex independent review, 2026-11-28 (each finding checked against the code by Claude)

Raw review: Codex CLI (configured default model, read-only sandbox). Status column: **confirmed** (checked in code or
on the live instance), **false** (disproved), **accepted risk** (true but bounded, documented). Decisions below
supersede R4, R11 (state storage), R13 (configuration place) and the hidden-input part of `contracts/signer-api.md`.

| # | Finding | Status | Decision |
|---|---|---|---|
| V1 | A stale form save (or an API edit) can overwrite corrected identity values after verification: `SubmitFormController` loads the signer outside our lock and `submitter.save!` writes the whole `values` column | confirmed (narrow window, real) | **Pin**: `Ccn::PassportPin` concern, one-line `include` in `app/models/submitter.rb` (model, not `lib/submitters`), `before_save`: when the signer's verification is `verified`, `corrected` or `staff_validated`, mapped identity fields are forced back to the pinned snapshot. Staff who must change identity use Resend (new form) |
| V2 | Identity fields editable in production | **false** — `GET /api/templates/{8,9,10,11}` 2026-11-28: every identity field `readonly: true`; editable = invitation-letter box, two certifications, place, date, signature, passport photo | Config validation still requires every mapped field to be read-only |
| V3 | Other completion paths (`PUT /api/submitters/:id` with field overrides, `POST /api/submissions` with `completed`, invite) | confirmed; staff-token paths only | accepted risk (staff are trusted); compensating control: WF2 alerts when a form on a passport template completes without a recorded outcome (T053) |
| V4 | Delegation / resubmission carry state to a new recipient | confirmed (delegation needs account config `allow_to_delegate`) | Config validation refuses the step when the account allows delegation; state lives in its own table keyed by submitter (V7), so resubmit paths do not copy it |
| V5 | Multipart refused on `/api/ccn/passport_verification` | **confirmed** — `lib/api_path_consider_json_middleware.rb` forces JSON on `/api` unless the path ends in `/attachments` | Upload route = `POST /api/ccn/passport_verification/attachments` |
| V6 | Hidden `values[<verification uuid>]` input can replace the PDF "Verified" marker | confirmed — `merge_default_values` merges `submitter.values` over the generated value | No hidden input; the verification field is created `readonly: true` (`form.vue:1216` keeps verification fields in the steps before the read-only filter; `validate_value!` then rejects any posted value) |
| V7 | `submitter.preferences` is serialised into every `form.*` webhook and API response | **confirmed** — `serialize_for_webhook.rb:29`, `serialize_for_api.rb:40` | State moves to a new table `ccn_passport_verifications` (additive migration, Constitution III; stock image ignores it), sensitive columns with Rails `encrypts` |
| V8 | Slug is a bearer credential; co-signer previews show all values | confirmed (same model as the whole signing form) | Config validation: single-submitter templates only; accepted risk documented (the passport data is the signer's own and already on the form) |
| V9 | Staff endpoint open to editors; caller-supplied actor | confirmed | `authorize!(:manage, current_account)` (admins only, like the other `/api/ccn` admin endpoints); actor recorded from the token's user; `validated_by` is a display name only; refused for final policy blocks (`expired`, `too_young`, `other_person`) → 422 `final_policy_block` |
| V10 | Stale jobs / stale tab decisions | confirmed | Every transition carries `attempt_id` or `proposal_id` and checks expected state + `revision` under lock; reading timeout = job scheduled with `perform_in(45s)`, not GET |
| V11 | Storage / worker exhaustion | confirmed | Request ≤ 25 MB total (checked on `CONTENT_LENGTH` before parsing), file ≤ 15 MB, ≤ 3 files, image ≤ 40 MP, PDF ≤ 10 pages; one job deadline 45 s with 10 s HTTP timeouts; ≥ 20 s between uploads per signer; ≤ 3 readings running per account (Redis counter), others wait |
| V12 | Live template settings reach old forms; rollback leaves issued forms gated | confirmed | Configuration lives in the verification **field's** `preferences` (snapshotted with `submission.template_fields`), not template preferences; rollback procedure lists pending gated submissions and either patches their snapshot (remove the field) or archives and re-sends them |
| V13 | WF2 cannot tell "verified" from the generic marker; loses `Passport fix.confirmed` | confirmed | WF2 fetches the outcome from `GET /api/ccn/submitters/{id}/passport_verification` and feeds `Passport check` / `Passport fix` (incl. `confirmed`) as today; legacy branch kept for old forms |
| V14 | Test rollout bypasses WF1/WF2/WF2b or hits real Billetweb in WF2b | confirmed | Test template ids allow-listed in WF1, WF2, WF2b, WF5; dry run enforced at **every** `update_order` (corrections and Approve) for test templates; test Notion records named `TEST — …` |
| V15 | Staff resend keyed on a reusable checkbox; not idempotent | confirmed | Notion stores `Blocked submitter` id and `Replacement submission` id; WF1 resumes create → validate → invite against that one id; stale decisions (record no longer Blocked) ignored |
| V16 | Delayed webhook can carry another attempt's state; files purged before delivery; no idempotency key | confirmed | Outcome payload built and stored at the transition (outcomes log in the table) with `event_id` + `revision`; the job sends the stored payload; WF5 de-duplicates on `event_id`; superseded files purged 7 days after supersession, never before their outcome was delivered; recipients `WebhookUrl.where(account_id:)` with the event (no linked-account fallback) |
| V17 | Progress clicks / `/p/:slug` reach the signature before the passport step | confirmed | accepted risk: the server gate at completion is authoritative; a signature drawn early has no effect until verification |
| V18 | Direct writes vs formulas / conditions / search; `merge_default_values` can create a stamp attachment | confirmed | Pure baseline reader (field `default_value` merged with `submitter.values`, no upstream call); config refuses mapped fields with formulas or conditions; `SearchEntries.enqueue_reindex` after a correction |
| V19 | Resubmission copies preferences | confirmed | solved by V7 |
| V20 | Audit trail cannot name the staff member without editing audit code | confirmed | Spec FR-029 amended: the audit shows "Identity verification: Verified"; who validated is recorded in the event data, the fork table and Notion, exposed by the staff GET (Constitution I wins) |
| V21 | Retry budget overstated; manual replay of ccn events unsupported | confirmed | Exact budget: attempts 0–10 (11 sends max), `2**attempt` min; manual replay from the settings page not supported for `ccn.*` events (documented) |
| V22 | `PUT fields` replaces the whole list; French names | confirmed | Setup = GET → modify → PUT of the full field list; one mapping per template (FR: `NOM`, `Prénoms`, `Date de naissance`, `Numéro de passeport`, `Passeport valable jusqu au`, `Nationalité`, `Photo du passeport`) |
| V23 | Comparison precedence ambiguous | confirmed | Order: policy blocks (expired, too_young, other_person) → any compared field unreadable → `unreadable` (retake) → clear differences → `corrections_proposed` → `match`. Conflicting passports across files of one attempt → `unreadable`. Strict ISO / DD/MM/YYYY date parsing. The last allowed attempt is settled before the cap applies |
| V24 | Release checks cannot prove their gates | confirmed | Tier probe straight to Azure with `curl` (not through the app); fixtures piped on stdin to `rails runner`; Reviews A–B before staging, C before production; SC-002 measured on ≥ 20 readings (p95) |

# Review round 2 — Codex, 2026-11-28 (checked by Claude; decisions supersede round 1 where they differ)

| # | Finding | Status | Decision |
|---|---|---|---|
| W1 | Pin `before_save` can still lose a race with an overlapping transaction | confirmed (window of milliseconds) | Decision and staff transitions lock the **submitter** row (`submitter.with_lock`) as well as the record; plus `Ccn::PassportRepinJob` at +5 s and +60 s after every pin and on `form.completed`'s own enqueue path (job scheduled from our transition, not from upstream code) re-applies pinned values if anything drifted and logs the drift. Fully closing the window would need a change in `lib/submitters/*` (Constitution I) — residual risk accepted and documented |
| W2 | Snapshots are conditional (`create_from_submitters.rb:224`, lazy `submit_values.rb:23`) | confirmed | WF1 always sends `values`, which writes the snapshot; before 8–11 change, a maintenance `rails runner` lists pending submissions on 8–11 without a snapshot and writes it (`Submissions.update_template_fields!`) so none gains the step. **Rollback procedure = archive and re-send** pending passport forms (no snapshot patching) |
| W3 | Delegation enabled later | partly false — `submit_form_delegate_controller.rb:20` requires account config `allow_to_delegate` at runtime | Upload and decision endpoints also refuse (422 `delegation_enabled`) when the account allows delegation; the single-submitter rule is checked on the effective field list, not only at template save |
| W4 | Final-policy blocks can be laundered through WF2b → WF1 → staff API on the replacement | confirmed | Staff API takes `origin_submitter_id` (the blocked one) and refuses (`final_policy_block`) when the origin's `blocked_reason` ∈ expired, too_young, other_person, or its revision differs from `origin_revision`; WF2b stops (Notion note + Slack) on those reasons before any write |
| W5 | Client required-step check sees an empty value for the verification field; T016 still mentions the hidden input | confirmed | `form.vue` edit marks the field satisfied in `submittedValues` when the component reports a server-verified state (no form input); T016 text corrected; tests verify → sign and accept → reload → sign |
| W6 | T016 posts to the unsuffixed URL | confirmed (leftover) | Fixed: `/api/ccn/passport_verification/attachments` |
| W7 | Resend not idempotent across crashes / parallel runs; invitation re-enqueued | confirmed | Operation key `replacement_of = <origin submitter id>:<origin revision>` stored in the new submission's `metadata`; WF1 first searches the person's submissions on the template for that key (create-or-return); invitation sent only if the submitter has no `sent_at` |
| W8 | Last retry ~17 h after first send; signed URLs minted at the transition; one `delivered_at` | confirmed | Outcomes store attachment ids; URLs minted at each send (24 h); delivery tracked per webhook URL; WF5 answers the webhook only after Drive + Notion are written (n8n "respond when last node finishes"), so a 2xx means filed; purge ≥ 7 days and after a 2xx from every subscribed URL |
| W9 | Body-size check after parsing; no `CONTENT_LENGTH`; refunds allow endless uploads | confirmed | First line of the upload action: missing `CONTENT_LENGTH` → 411, > 25 MB → 413, before any `params` access; hard cap of **15 uploads** per signer including refunded ones (`uploads_total`) |
| W10 | FK without deletion policy blocks permanent deletion | confirmed | `submitter_id` FK `on_delete: :cascade`; jobs tolerate a deleted record; spec: permanent deletion of a submission with a record |
| W11 | An early signature can be rendered on the corrected document | confirmed | On `accept`, the server clears the signer's `signature` / `initials` values (our code, server-side) so a fresh signature is required after corrections; a stale tab cannot restore it because those values are pinned **empty** until the signer saves a new one after `decided_at` |
| W12 | Staff contract still shows top-level `preferences.ccn_passport`; validation after save; French mappings | confirmed | Contract fixed (field preferences); validation runs on the final field list **before** save (invalid PUT leaves the template unchanged); T059 lists the FR mapping for 8–9 |
| W13 | FR-003 / SC-003 unconditional vs API exception | confirmed | FR-003 scoped to the signer; SC-003 counts forms completed by signers; WF2 detects enrolment from the staff GET (record exists), not from the snapshot |
| W14 | T012 still calls `merge_default_values`; best result chosen before conflict check | confirmed (leftover) | Pure reader only; all readable files compared for conflict before choosing |
| W15 | 30 s leftovers; deadline starts at upload while queued; no revision in jobs; enqueue inside transaction | confirmed | Queue deadline 5 min (still queued → service failure), running deadline 45 s from job start; concurrency via expiring Redis leases (60 s); jobs carry `revision` + `attempt_id`; all enqueues `after_commit` |
| W16 | `Passport photo` value only set on match; resubmit copies files and marker | confirmed | File value set on every settled outcome and pinned; first upload of a resubmitted signer clears copied passport file values (the copied marker never satisfies the gate: no event) |
| W17 | `manage Account` also admits integration/superadmin; session preferred over token; GET schema incomplete | confirmed | Staff API requires `X-Auth-Token` and `current_user.role == 'admin'`; GET schema adds `pinned`, `validated_by_user_id`, `validated_by_name`, `validated_at`, `outcome: none` |
| W18 | WF5 guard relies on the editable `template.test` | confirmed | Every `update_order` in WF5/WF2b checks an allow-list of test template **ids** held in n8n; release gate includes S11, S12 and the full WF2b → WF1 → WF2 path with both dry-run branches |
| W19 | Retry wording; replay of `ccn.*` events raises in upstream handlers | confirmed | Feature policy = 11 sends; `/api/ccn/webhooks/.../resend` (fork-owned) returns 422 `unsupported_event`; the settings-page Resend button is upstream and would error — accepted, documented ("do not use Resend on ccn events") |
| W20 | A refused 5 MB request does not prove F0 | confirmed | Tier read from the Azure resource's SKU (portal or `az cognitiveservices account show`, Luciano) plus a successful small control request |

Design-review loop stops here (two rounds, Constitution IV caps attempts at three): remaining verification happens on
the code at Reviews A–C.
