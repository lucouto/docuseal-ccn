# 007 — Passport gate: never trap a real person (lenient gate)

Status: approved by Luciano on 2026-12-05 (« oui, lance »). Builds on 004 (passport verification) and 005 (viewfinder).

## Why

On 2026-12-05 a real registrant was blocked before signing. Ten readings
in eight minutes all ended `unreadable`, always for ONE field: `first_names` (confidence 0.426, a finger covered part of
the page). Surname, birth date, passport number and expiry were all read clearly and all matched the form. Identity was
proven, but the rule « any compared field unreadable ⇒ unreadable » blocked him, then `attempts_exhausted`. Staff had to
step in (Needs review → staff validation → corrected form), and the shorter reading then overwrote the first names.

The goal of the WYD team is now to make registration EASY. The gate must stop only genuine policy problems.

## Rules (what changes)

R1 — **Identity proven ⇒ pass with doubts.** When `surname`, `birth_date` and `passport_number` all have status
`match`, any other compared field that is `unreadable` (today: `first_names`, `expiry`) no longer makes the verdict
`unreadable`. New verdict `:match_with_doubts`: the record becomes `verified` (signer goes on to sign, no extra step) and
the outcome carries `doubtful_fields` (array of field names, e.g. `["first_names"]`). Policy checks keep priority:
`expired`, `too_young`, `other_person` still block (an unreadable expiry cannot trigger `expired`, as today).
A field that is `differs` (clearly read, different) keeps today's behaviour (corrections proposed / needs_review).

R2 — **Tell the signer which field could not be read.** When a reading is `unreadable` and the comparison has rows
with status `unreadable`, the step shows a message naming those fields in the signer's language (FR for templates
8–9, EN for 10–11, existing i18n file `ccn_passport_i18n.js`), plus the hint « check that your finger does not cover
the page, including the two coded lines at the bottom ». Generic message stays for the no-passport-recognised case.

R3 — **No dead end after repeated failures.** When `failed_readings` reaches `fail_threshold` (config, default lowered
from 3 to **2**), the gate no longer blocks with `unreadable`. It lets the signer continue: state `verified` with
outcome `unverified_pass` (method `lenient`) and `doubtful_fields` = every compared field not `match` in the best
reading (all five if nothing was read). The uploaded passport file(s) stay attached exactly as for a verified pass, so
WF2 files them on Drive. `max_attempts` (10) and `attempts_exhausted` remain only as an abuse cap. `service_unavailable`
(reading service down) follows the same lenient path after the threshold instead of blocking.

R4 — **Pinning.** For `match_with_doubts` and `unverified_pass`, pin only the fields with status `match`; doubtful
fields keep the form value and stay unpinned (the signer may still not edit locked fields: no change to field locking).

R5 — **Reporting.** Webhook payload (`ccn.passport_verification`), staff GET (`/api/ccn/submitters/:id/passport_verification`)
and the `complete_verification` audit event expose `outcome` (`verified` | `match_with_doubts` | `unverified_pass` |
existing values) and `doubtful_fields`. Never include raw passport values beyond what is exposed today.

R6 — **Only a passport passes** (Luciano, 2026-12-05: « il faut bloquer tout ce qui n'est pas un passeport »). The
lenient pass of R3 requires that at least one reading recognised a passport (non-empty comparison). If no passport was
ever recognised — another document such as an ID card, nothing read at all, or the reading service down from the
start — the threshold blocks as before 007 (`unreadable` or `service_unavailable`, support informed, staff path
unchanged). The signer sees « Ce document n'est pas reconnu comme un passeport. Seul le passeport est accepté (pas la
carte d'identité) » / EN equivalent.

## Out of scope

Field locking, the viewfinder UX, corrections flow for `differs`, staff validation API (004 US7), n8n workflows
(handled in the WYD project: WF2 maps `doubtful_fields` to Notion, see `automation/simplification-2026-12/`).

## Acceptance

- Unit specs for `PassportComparison`: real-case-like reading (4 clear matches, first_names conf 0.43) ⇒
  `:match_with_doubts`, `doubtful_fields == ["first_names"]`; expiry unreadable + identity proven ⇒ same with
  `["expiry"]`; surname unreadable ⇒ still `:unreadable`; policy blocks unchanged; `differs` unchanged.
- `PassportVerification` specs: 2 unreadable readings ⇒ `verified`/`unverified_pass`, files attached, no `blocked`;
  `max_attempts` cap still blocks; service failures past threshold ⇒ lenient pass.
- Pin spec: doubtful field not pinned.
- Webhook/staff GET specs include `outcome` + `doubtful_fields`.
- Vue: message lists the unreadable fields (FR/EN); eslint clean.
- rubocop, erb_lint, brakeman clean locally; rspec green on CI.
- No production deploy, no template change: test template only, after Luciano's go.
