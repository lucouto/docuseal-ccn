# 007 implementation notes

## Files changed

| Area | Files |
|---|---|
| Comparison and configuration | `lib/ccn/passport_comparison.rb`, `lib/ccn/passport_config.rb` |
| Settlement and reporting | `lib/ccn/passport_verification.rb`, `lib/ccn/passport_webhook_payload.rb`, `app/models/ccn_passport_verification.rb`, `app/controllers/api/ccn_passport_verifications_controller.rb`, `app/controllers/api/ccn_submitter_passport_verifications_controller.rb` |
| Signer messages | `app/javascript/submission_form/ccn_passport_step.vue`, `app/javascript/submission_form/ccn_passport_i18n.js`, `config/locales/ccn/ccn.yml` |
| Specs and synthetic fixture | `spec/lib/ccn/passport_comparison_spec.rb`, `spec/lib/ccn/passport_config_spec.rb`, `spec/requests/ccn_passport_verification_spec.rb`, `spec/support/ccn_passport_helpers.rb`, `spec/fixtures/ccn_passport/first_names_unreadable.json` |
| Fork register and contracts | `CCN-CHANGES.md`, `docs/openapi-ccn.json`, `specs/004-passport-verification/contracts/webhook-ccn-passport-verification.md`, this file |

All changes are in fork-owned files. The worktree had no root `CLAUDE.md`. The operations guide at `../DocuSeal/CLAUDE.md` is the one referenced by `LOOP-STATE.md`.

## Decisions

- Both new outcomes use the existing `verified` state and the existing `complete_verification` event within the attempt's locked transition. The event data carries the outcome and field names, with `method: lenient` for `unverified_pass`. Staff GET falls back to the existing state for old settled records. New webhooks carry an array even when empty. Retries of historical webhooks use their stored payloads.
- A reading with both a clear discrepancy and an unreadable field goes to the existing `needs_review` path. Previously it asked for a retry. Staff review prevents the clear discrepancy from passing at the retry threshold. A fully readable, anchored discrepancy still proposes corrections. The three policy checks take priority.
- The best retry reading has the most confirmed matches. Ties favor a comparison with rows, then the latest reading. The retry notice describes the latest attempt. A lenient pass uses the chosen reading and its own files. Pending retries keep those files eligible for settlement. Older records can contribute their last saved unreadable reading when its files still identify the attempt. A service-only pass uses the files from the last upload. An empty comparison reports all five fields as doubtful.
- The configured threshold applies independently to failed readings and consecutive service failures. Service failures still refund the reading attempt and count toward the existing upload limit. The attempt or upload cap takes precedence when the same failure also reaches the lenient threshold. Full matches, matches with doubts, and ordinary correction proposals can still settle on the last allowed upload.
- The two lenient outcomes pin the compared fields with confirmed matches and the passport files. Nationality is outside the comparison. The existing submitted or snapshotted values remain in place for other fields, subject to the existing field locks.
- The supplied untracked `spec.md` remains in the original worktree. It was excluded from the commits because it contains incident details.

## Acceptance evidence

| Criterion | Spec file and example |
|---|---|
| R1, synthetic reading with four matches and given names at confidence 0.426 | `spec/lib/ccn/passport_comparison_spec.rb` — `passes with doubts when only the given names are unreadable` |
| R1, unreadable expiry or surname | Same file — `passes with doubts for an unreadable expiry without applying the expiry policy`, `keeps the reading unreadable when the surname is unreadable` |
| R1, policy precedence and corrections | Same file — `applies expiry before age, identity and unreadable fields`, `applies age before identity and unreadable fields`, `applies the identity block when surname and birth date clearly differ despite unreadable fields`, `proposes the clearly read number and complete given names`, `sends a clear difference with an unreadable field to staff review without proposing changes` |
| R2, unreadable field keys and localized list | `spec/requests/ccn_passport_verification_spec.rb` — `returns unreadable field keys and statuses for the retry notice`. The local Vue smoke check compiled the template and exercised `noticeFor` with all five labels, the two coded lines hint, the generic fallback and the service notice in French and English. |
| R3, default and override | `spec/lib/ccn/passport_config_spec.rb` — `defaults to two failed readings and honors an explicit threshold` |
| R3, two failed readings allow signing and keep files | `spec/requests/ccn_passport_verification_spec.rb` — `lets the signer complete after two unreadable readings and keeps the attached passport files`, `keeps the best unreadable reading and its files when a later retry is worse` |
| R3, service failure and abuse cap | Same file — `passes after two service failures without counting them as reading attempts`, `blocks for good when the last allowed attempt settles without success (attempt cap)` |
| R4, pinning and preserved form values | Same file — `lets a match with doubts complete and pins only matching fields and the passport files`, `keeps the best unreadable reading and its files when a later retry is worse` |
| R5, webhook | Same file — `delivers the stored match with doubts outcome, field names and file URLs to the owning account`, `keeps the best unreadable reading and its files when a later retry is worse` |
| R5, staff GET | Same file — `reports match with doubts and the doubtful fields on staff GET`, `reports unverified pass with every unreadable field on staff GET`, `validates for an admin token, records the actor, and lets the signer complete without upload` |
| R5, completion audit | Same file — `lets a verified signer complete; the audit trail records the verification`, `lets a match with doubts complete and pins only matching fields and the passport files`, `passes after two service failures without counting them as reading attempts` |

## Local checks

```sh
bundle exec rubocop --cache-root /private/tmp/ccn-007-rubocop-cache --cache false \
  lib/ccn/passport_comparison.rb lib/ccn/passport_config.rb lib/ccn/passport_verification.rb \
  lib/ccn/passport_webhook_payload.rb app/models/ccn_passport_verification.rb \
  app/controllers/api/ccn_passport_verifications_controller.rb \
  app/controllers/api/ccn_submitter_passport_verifications_controller.rb \
  spec/lib/ccn/passport_comparison_spec.rb spec/lib/ccn/passport_config_spec.rb \
  spec/requests/ccn_passport_verification_spec.rb spec/support/ccn_passport_helpers.rb
bundle exec erb_lint ./app
bundle exec brakeman -q
./node_modules/.bin/eslint app/javascript/submission_form/ccn_passport_i18n.js \
  app/javascript/submission_form/ccn_passport_step.vue
node --test spec/javascript/ccn_passport_mrz.test.mjs spec/javascript/ccn_passport_quality.test.mjs
git diff --check
```

- RuboCop passed for all 11 changed Ruby files. The default cache path was outside the sandbox, so the final run used the temporary path above.
- ERB lint passed for 396 files with a Ruby-parser compatibility warning. No ERB files were changed.
- Brakeman passed with zero errors and zero security warnings. It reported six existing ignored warnings.
- ESLint passed for both changed files using a temporary link to the main checkout's installed dependencies. Browserslist printed its stale-data notice.
- All 15 existing passport JS tests passed. The Vue retry smoke check passed in both languages.
- The 41 comparison examples passed with only Active Support and the comparator loaded. A separate smoke check exercised the state-machine code with in-memory stand-ins for persistence, the audit event and the webhook. The OpenAPI schema, fixture and locale files parsed successfully. `git diff --check` passed.

## Pending

- The Rails request specs and full RSpec suite need CI. This Mac lacks the app's local test services and native dependencies.
- No template or production changes were made. A live test would use the test template after Luciano's go.
- The original worktree's index lives in the sibling checkout's protected Git directory. `git add` failed with `Operation not permitted`. The commits were prepared on `ccn-007-lenient-gate` in a temporary local clone and packaged as a Git bundle. The original worktree contains the edits and still points at `851843c0`. Nothing was pushed.
