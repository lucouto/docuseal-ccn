# Feature Specification: Passport verification inside the signing form

**Feature Branch**: `ccn` (spec directory `004-passport-verification`)

**Created**: 2026-11-28

**Status**: Draft

**Input**: User description: "Passport verification step inside the DocuSeal signing form (CCN fork), for the WYD 2027
registration templates 8–11 (FR/EN, Pack 1/Pack 2). Move the passport check INTO the form, BEFORE the signature: the
signer photographs the passport identity page with the phone's own camera app or uploads a photo or a PDF; the passport
is read immediately, compared with the form data, and the form can only be signed once form and passport agree."
Decisions by Luciano, 2026-11-28: (1) unreadable passport or reading service down → block, invite to try later, then
message support and mark "Needs review" in Notion; (2) differences → shown to the signer, who accepts (form, Billetweb
and Notion updated, then signs) or refuses (message to support); (3) passport expired or expiring before 08/02/2028
(Pack 2) / 10/02/2028 (Pack 1) → signing blocked with "renew your passport", message to support; (4) capture with the
phone's own camera app, PDF upload allowed. Later the same day: "make a test form before changing the production
forms". Clarifications, same day: Q1 → support checks the passport file in Google Drive against the form and Notion
and, when the information is good, takes the "Needs review" decision so that the person signs the corrected form
without submitting the passport again; Q2 → staff keep approving in Notion at first, automatic accreditation later.

**Term used below** — **Blocked**: the state the automation gives a Notion registration record when the in-form check
stops a signer, meaning "support must check". It is distinct from the existing staff decision **Needs review**, which
in WF2b writes the passport values to Billetweb and re-sends the corrected form; setting that decision automatically
would make WF2b carry it out at once. Luciano's decision (1) "mark Needs review in Notion" is read as "put the record
in front of support", i.e. Blocked.

## Context

Today (production `3.2.4-ccn.9`, n8n WF1/WF2) the registration form is pre-filled from Billetweb, every identity field
is read-only for the signer, and the "Passport photo" upload is the last step, after the signature. The passport is
only read (by an automatic document-reading service) and compared with the form **after** signature; staff then decide
in Notion. Errors therefore surface late: a signed form with a wrong surname or passport number must be corrected in
Billetweb and re-sent for a second signature.

This feature moves the reading and comparison into the form itself, before the signature, so that a form is signed
only once its identity data matches the passport.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Passport matches, the signer signs (Priority: P1)

A registrant opens the form on their phone, reviews the pre-filled data, reaches the passport step, taps "Take a photo
of your passport", photographs the identity page with the phone's camera app and confirms. Within seconds the form
shows "Passport verified ✓" with the data that was checked. Only then can they go on to the signature.

**Why this priority**: it is the main path (most registrants typed their data correctly) and it already removes the
post-signature check for them.

**Independent Test**: on staging, with the test template, create a submission pre-filled with the data of a test
passport, open the link on a phone, photograph that passport: the step reports "verified", the signature step becomes
available, the completed submission carries the passport file and the audit trail reads "Identity verification:
Verified".

**Acceptance Scenarios**:

1. **Given** a form pre-filled with data identical to the passport, **When** the signer submits a sharp photo of the
   identity page, **Then** the passport is read, each compared field is shown as matching, the step is marked
   verified, and the signature step becomes available.
2. **Given** the signer has not completed the passport step, **When** they try to reach or complete the signature by
   any means (navigation, direct request), **Then** completion is refused.
3. **Given** a verified passport, **When** the form is completed, **Then** the passport file is attached to the
   submission exactly as the current "Passport photo" upload is (so the existing filing to Google Drive keeps working)
   and the audit trail shows the identity verification.
4. **Given** the signer is on a phone, **When** they reach the passport step, **Then** they can open the phone's own
   camera directly or choose an existing photo or PDF; **Given** a computer, **Then** they can upload a photo or PDF,
   or open the same link on their phone.
5. **Given** a passport whose name has accents and a form without them (or the reverse), or given names separated by
   commas, **When** compared, **Then** they are treated as matching.

---

### User Story 2 - Differences are proposed as corrections (Priority: P1)

The passport is read but some form values differ from it (a typo in the passport number, a missing second first name,
a surname shortened in Billetweb). The form lists each difference, "Form: X → Passport: Y", and asks the signer to
accept the corrections. If they accept, the form is updated with the passport values, the registration is updated in
Billetweb and Notion, and the signer goes on to sign. If they refuse, the form stays blocked and support is told.

**Why this priority**: it turns the most common post-signature correction loop (correct Billetweb, re-send, re-sign)
into one tap before signing.

**Independent Test**: pre-fill the test form with a deliberately wrong passport number and a missing middle name,
photograph the test passport: two differences are listed; accept: the form now shows the passport values and can be
signed; Billetweb and Notion show the corrected values within minutes. Repeat and refuse: the form cannot be signed and
support receives a message.

**Acceptance Scenarios**:

1. **Given** form values that differ from a clearly read passport, **When** the reading completes, **Then** every
   difference is listed with the form value and the passport value, in the signer's language.
2. **Given** the list of differences, **When** the signer accepts, **Then** the form's values are replaced with the
   values read from the passport by the server (never values sent by the signer's browser), the signature step
   becomes available, and the registration automation is notified so that Billetweb and the Notion record are
   updated with the same values.
3. **Given** the list of differences, **When** the signer refuses, **Then** the form cannot be signed, the signer sees
   that the team has been informed and will contact them, support receives a message, and the Notion record is marked
   "Blocked".
4. **Given** a field the reading service could not read clearly, **When** it differs from the form, **Then** it is not
   proposed as a correction; the passport is treated as unreadable for that field (User Story 3).
5. **Given** the surname **and** the date of birth both differ, **When** the reading completes, **Then** no correction
   is proposed (the document likely belongs to someone else): signing is blocked and support receives a message.

---

### User Story 3 - Unreadable passport or reading service down (Priority: P1)

The photo is blurred, cropped, shows another document, or the reading service does not answer. The signer is told
what went wrong and how to retake the photo (flat, whole page, no glare, the two lines at the bottom visible). If it
keeps failing, they are told to try again later; support is told and the Notion record is marked "Blocked".

**Why this priority**: without it, a blocked signer has no way out; the gate must never become a dead end.

**Independent Test**: submit a photo of a blank page three times: each time the signer gets retake advice; after the
third failure support receives one message and Notion shows "Blocked". Make the reading service unreachable on
staging: the signer sees "try again later" and support is told.

**Acceptance Scenarios**:

1. **Given** a photo where no passport is recognised (another document, blank, too blurred), **When** reading
   completes, **Then** the signer sees a specific message and retake advice, and can try again immediately.
2. **Given** three failed readings for the same signer, **When** the third fails, **Then** the signer is invited to try
   again later, support receives one message, and the Notion record is marked "Blocked".
3. **Given** the reading service does not answer or answers with an error, **When** the signer submits, **Then** the
   signer sees "Verification is temporarily unavailable, please try again later", the attempt does not count against
   the signer's cap, and support is told if the service is still failing on a later attempt.
4. **Given** a signer who reached the attempt cap, **When** they submit again, **Then** no reading is made and they are
   told that the team has been informed.

---

### User Story 4 - Passport expired or expiring too early (Priority: P1)

The passport is read correctly but it is expired, or it expires before 10/02/2028 (Pack 1) or 08/02/2028 (Pack 2).
The form explains that a passport valid until that date is required and that the signer must renew it; signing is
blocked and support is told.

**Why this priority**: a registrant who travels with such a passport is refused boarding or entry; this must be caught
before they pay.

**Independent Test**: use a test passport expiring in 2027 with the Pack 1 test form: the signer sees the "renew your
passport" message with the required date, cannot sign, and support receives a message.

**Acceptance Scenarios**:

1. **Given** a passport read with an expiry date before the pack's required date, **When** reading completes,
   **Then** signing is blocked, the signer sees "renew your passport" with the required date, support receives a
   message and the Notion record is marked "Blocked".
2. **Given** a passport expiring on or after the required date, **Then** this rule does not block.
3. **Given** a date of birth read after 31/12/2008, **When** reading completes, **Then** signing is blocked with the
   age rule, and support is told. *(Same treatment as expiry; the age rule already exists on the form.)*

---

### User Story 5 - Test form before production forms (Priority: P1)

Before the four production registration forms change, the whole feature is exercised on a dedicated test form that the
registration automation never sends to registrants.

**Why this priority**: Luciano's explicit requirement; production forms are live with real registrants.

**Independent Test**: the test form exists, has the passport step, and every story above has been run on it (staging
first, then production) before templates 8–11 are touched.

**Acceptance Scenarios**:

1. **Given** the feature is deployed, **When** it is first enabled, **Then** it is enabled only on a test template (a
   copy of a production registration form, named as a test, in a test folder), never on templates 8–11.
2. **Given** the test template, **Then** the automation that sends registration forms (WF1) never uses it, and a
   signature on it never accredits anyone in Billetweb: for the test template the automation runs Billetweb in dry run
   (it records the exact request it would send in the Notion test record and the automation log, and sends nothing),
   while Notion updates and support messages run for real.
3. **Given** all stories pass on the test template on staging and then on production, **When** Luciano confirms,
   **Then** the passport step is added to templates 8–11.
4. **Given** templates 8–11 receive the step, **Then** forms already sent before that moment keep the old behaviour
   (upload after signature, check after signature).

---

### User Story 7 - Support unblocks a signer without a second passport upload (Priority: P1)

A signer is blocked (photo the service cannot read although the passport is fine; corrections refused; a difference
only a human can settle). Support opens the passport file, already filed in the person's Google Drive folder, compares
it with the form data and the Notion record, corrects what needs correcting, and takes the **Needs review** decision.
The person then receives the corrected form and signs it; the passport step is already satisfied, because staff
validated the passport, so they are not asked for it again.

**Why this priority**: the goal is a signed form with the right information on it; every blocking path must end there,
and asking a blocked person to start the photo again would add friction exactly where it already failed.

**Independent Test**: on the test template, get a signer blocked by refusing corrections; check that the passport file
and the values read are in Drive and Notion; take "Needs review": a corrected form arrives, its passport step shows
"already checked by our team" and asks for nothing, it can be signed, and its audit trail shows the identity verification; the staff member who validated it is recorded for staff.

**Acceptance Scenarios**:

1. **Given** any blocking outcome, **When** the signer is blocked, **Then** the passport file(s) are filed in the
   person's Drive folder and the values read (with the differences) are on the Notion record, before support is told,
   so support never needs DocuSeal to check.
2. **Given** a Blocked record, **When** support takes "Needs review" after checking, **Then** Billetweb is corrected
   (from the clearly read passport values, plus any correction support made by hand) and a corrected form is sent to
   the person with the passport step marked as validated by staff.
3. **Given** that corrected form, **When** the person opens it, **Then** the passport step shows "Passport already checked by our team" and asks
   for nothing (no upload); they review and sign; the audit trail shows the identity verification and the staff record shows who validated it.
4. **Given** the passport itself is not acceptable (expired, expiring too early, another person's), **When** support
   checks, **Then** they do not take "Needs review"; the person renews or sends the right passport, Billetweb is
   updated, and the normal "Resend" sends a form **with** the passport step.
5. **Given** a form re-signed after a staff validation, **When** the post-signature filing runs, **Then** the validated
   passport stays in the person's folder (it is not moved to "Superseded" with the previous signed form).

---

### User Story 6 - Staff are told, with enough to act (Priority: P2)

Every support message (refused corrections, unreadable after retries, service down, expired passport, likely different
person) reaches contact@wyd2027.org and says who, which form, why, and what the signer saw, with a link to the Notion
record and to the passport file.

**Why this priority**: the blocking paths are only acceptable if support can pick them up without investigation.

**Independent Test**: trigger each blocking path once on the test form: five messages arrive, each with name, order
reference, reason, values read vs form values, and the two links.

**Acceptance Scenarios**:

1. **Given** any blocking outcome, **Then** exactly one support message is sent per outcome per signer (no repeat on
   every retry), and the Notion record is marked "Blocked" with the reason in its notes.
2. **Given** the same blocking outcome, **Then** exactly one line is posted in #registrations with name, order
   reference, reason and a link to the Notion record (no passport data in Slack).

### Edge Cases

- Signer uploads several files in one attempt (front cover + identity page): the best passport reading among them is
  used, and the files of that attempt are kept together.
- Signer uploads a HEIC photo (iPhone default) or a multi-page PDF: accepted; only the identity page needs to be
  readable.
- A file is too large or not an image/PDF: refused before reading, with a clear message.
- Passport from a country whose names are not in Latin script: the Latin-script lines (the two machine-readable lines
  at the bottom) are used.
- The signer leaves after accepting corrections but before signing: the corrections stay applied (form, Billetweb,
  Notion reflect the passport); on return, the form opens at the signature step with the passport already verified.
- The signer accepts corrections, then the staff re-send a new form (Notion "Resend"): the new form starts its own
  verification.
- Form re-sent after an expired-passport block, once the signer has renewed and updated Billetweb: the new form's
  verification runs on the new passport.
- The reading service is slow (more than a few seconds): the signer sees progress and is never left without an answer;
  past a time limit it counts as "service down".
- Two browser tabs submit at once: one reading result applies; corrections cannot be applied twice.

## Requirements *(mandatory)*

### Functional Requirements

**Gate**

- **FR-001**: A template MUST be able to carry a passport verification step, configured per template (off by default;
  no other template changes behaviour).
- **FR-002**: When a template carries the step, it MUST come before the first signature in the signer's flow.
- **FR-003**: A form carrying the step MUST NOT be completable **by the signer** until the passport is verified (data matching, after
  accepted corrections if any); the refusal MUST hold for any route of completion, not only the visible page.
- **FR-004**: The completed submission's audit trail MUST show the identity verification.
- **FR-005**: Submissions created before the step was added to their template MUST keep their original behaviour.

**Capture**

- **FR-006**: On a phone the signer MUST be able to open the phone's camera directly from the step, or pick an existing
  photo or a PDF; on a computer, upload a photo or PDF, with an invitation to use the phone instead.
- **FR-007**: Accepted inputs: common photo formats (including the iPhone default format) and PDF, up to a size limit
  stated on the step; other files are refused before any reading.
- **FR-008**: The step MUST show short capture guidance (whole identity page, flat, no glare, bottom lines visible) in
  French or English following the form's language.
- **FR-009**: Only the file(s) of the attempt that settled the outcome (the verified passport, or the last attempt
  when blocked) MUST stay attached to the submission, as the current upload is, so that they reach the completion
  notification and the existing Drive filing. Files of superseded attempts MUST be removed from the submission (within 7
  days of being superseded, and never before the outcome they belong to has reached the automation) and never filed in
  Drive as the person's passport.

**Reading and comparison**

- **FR-010**: The passport MUST be read on the server; the browser never receives reading-service credentials.
- **FR-011**: Compared fields: surname, first names, date of birth, passport number, passport expiry date. The
  nationality read from the passport is displayed to the signer and passed to support, but never compared, never
  proposed as a correction and never a reason to block.
- **FR-012**: Comparison MUST ignore case, accents, punctuation and extra spaces, and accept given names separated by
  commas. A value counts as "clearly read" only when the visual zone and the machine-readable lines agree or the
  reading confidence is high; the rules already tuned in the current post-signature check are the baseline.
- **FR-013**: The result MUST be shown within the same screen: each field as matching, differing (form → passport), or
  unreadable.

**Outcomes**

- **FR-014**: All fields match → the step is verified and the signer proceeds.
- **FR-015**: Some fields differ and were clearly read → the differences are proposed together; the signer accepts or
  refuses the whole set.
- **FR-016**: Accept → the form values are replaced with the values the server read (never values from the browser);
  the step is verified; the registration automation is notified with the corrected values so that Billetweb and
  Notion are updated.
- **FR-017**: Refuse → signing is blocked, support is notified, Notion marked "Blocked".
- **FR-018**: Surname and date of birth both differ → no correction proposed; blocked; support notified; Notion "Blocked".
- **FR-018b** (review C, 2026-11-28): corrections are proposed only when the surname or the birth date already matches the
  form; differences without that anchor (e.g. a blank birth date and a different surname, or a blank identity) →
  blocked `needs_review` (staff may validate), support notified.
- **FR-019**: Passport expired or expiring before the pack's required date (Pack 1: 10/02/2028; Pack 2: 08/02/2028), or
  date of birth after 31/12/2008 → blocked with the matching message ("renew your passport" with the date, or the age
  rule); support notified; Notion "Blocked". The required dates MUST be configuration, not code.
- **FR-020**: Unreadable (no passport recognised, or a compared field not clearly read) → retake advice, retry allowed;
  after 3 failed readings → "try again later", support notified once, Notion "Blocked".
- **FR-021**: Reading service unavailable or past a time limit → "temporarily unavailable, try again later"; the
  attempt does not count toward the cap; support notified when it fails again on a later attempt.
- **FR-022**: Readings per signer MUST be capped (default 10); beyond the cap no reading is made and the signer is told
  the team has been informed.

**Notifications**

- **FR-023**: Each blocking outcome MUST produce exactly one support message to contact@wyd2027.org per signer and
  reason, containing: name, order reference, form, reason, form vs passport values, what the signer was shown, a link
  to the Notion record and to the passport file. The same outcome MUST also post one line in the Slack channel
  #registrations (name, order reference, reason, link to the Notion record), without the passport values.
- **FR-024**: Each outcome (verified, corrections accepted, blocked with reason) MUST be available to the registration
  automation, which updates Notion (and Billetweb for accepted corrections).
- **FR-025**: The automation that runs after signature MUST use the in-form verification result instead of reading the
  passport a second time, and MUST keep filing the signed form and passport to Drive.

**Support path and accreditation**

- **FR-028**: On any blocking outcome, the file(s) of the settling attempt (FR-009) and the values read MUST reach the person's Drive folder and
  Notion record before the support message is sent.
- **FR-029**: Support's "Needs review" decision on a Blocked record MUST correct Billetweb and send a corrected form
  whose passport step is already satisfied as "validated by staff"; the audit trail MUST show the identity verification; the staff
  member (the authenticated account user) and time MUST be recorded with the verification and available to staff
  (the signed audit trail itself is upstream code that the fork does not modify, so it does not name them).
- **FR-030**: A form whose passport step was validated by staff MUST NOT ask for the passport again, and the
  post-signature filing MUST keep the validated passport in the person's folder.
- **FR-031**: Only staff (through the automation, with the account's credentials) can mark a passport step as validated
  by staff; a signer can never do it from the form.
- **FR-032**: After a verified signature, Billetweb accreditation MUST stay a staff decision ("Approve" in Notion) in
  this version; switching to automatic accreditation later MUST be a configuration change in the automation, not a
  change to the fork.

**Rollout**

- **FR-026**: The step MUST first be enabled on a dedicated test template (copy of a production registration form, in a
  test folder, never used by the sending automation, never accrediting in Billetweb), on staging then production. For the test template every Billetweb write is a dry
  run: the exact request is recorded in the Notion test record and the automation log, nothing is sent to Billetweb.
- **FR-027**: Templates 8–11 MUST receive the step only after every user story has passed on the test template on
  production and Luciano has confirmed.

### Key Entities

- **Passport verification (per signer)**: attempts made, current state (pending / verified / corrections proposed /
  corrections accepted / blocked + reason), the values read with their confidence, the differences proposed, the
  signer's decision and its time. Part of the signer's record; feeds the audit trail and the automation.
- **Verification settings (per template)**: whether the step is on, which form fields hold surname, first names, date
  of birth, passport number, expiry and nationality, the required expiry date for that template's pack, the attempt
  cap, and the support address.
- **Support message**: one per signer per blocking reason; who, which form, why, values, links.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: A registrant with correct data completes the passport step in under 2 minutes on a phone, from reaching
  the step to "verified".
- **SC-002**: The answer (verified, differences, or retake advice) appears within 15 seconds of submitting the photo in
  95% of attempts.
- **SC-003**: No form on a template with the step is completed by a signer without a verified passport (0 exceptions in the
  audit of all completed submissions after rollout).
- **SC-004**: Forms needing a second signature because of identity errors found after signature drop by at least 80%
  compared with October–November 2026.
- **SC-005**: Every blocked signer is known to support within 5 minutes of the block (one message, Notion "Blocked").
- **SC-006**: All stories pass on the test template on staging and production before any production registration form
  changes.

## Assumptions

- The reading service already used by WF2 (Azure Document Intelligence, ID document model) is reused; its cost per
  reading is acceptable at the expected volume (tens to low hundreds of registrants), and the attempt cap bounds abuse.
- Billetweb and Notion are updated by the existing n8n automation, not by DocuSeal; this feature includes the changes to
  those workflows (receive the outcomes, write corrections, mark records "Blocked", carry out the support decision, send or relay support messages).
- "Blocked" is a new Stage option of the existing Notion registration database (approved by Luciano 2026-11-28,
  together with a "Passport validated by staff" checkbox and a "Corrected" option for "Passport check"); "Needs review" and "Approve" keep
  their WF2b meaning (Decision property).
- Support messages are sent by the n8n automation through its Brevo connection, from `contact@wyd2027.org` (the
  address the WYD templates already use as sender), to `contact@wyd2027.org`.
- Corrections are all-or-nothing (one decision for the set) to keep the step simple; per-field choice is out of scope.
- A live in-browser camera viewfinder (glare/blur detection, auto-capture) is out of scope for this version.
- Three failed readings before escalation and a cap of 10 readings are defaults, adjustable per template.
- Staging never sends e-mail; support-message tests on staging check the message content, not delivery.
- Accepted risks (review round 1, research V3, V8, V17): staff with an API token can still complete or edit a form
  through staff-only API paths (WF2 alerts when a passport form completes without a recorded outcome); the signing link
  is a bearer credential as for every DocuSeal form; a signer can reach the signature screen early, but the server
  refuses completion until verification.
- The feature applies to single-signer templates on accounts that do not allow delegation.

## Clarifications

### Session 2026-11-28

- Q: Once support has handled a blocked signer, how does the signer get to sign? → A: Option C. Support checks the
  passport file in Google Drive against the form and Notion; when the information is good, support takes the
  "Needs review" decision and the person signs the corrected form without submitting the passport again (User Story 7,
  FR-028–FR-031). When the passport itself is unacceptable, the normal "Resend" sends a form with the passport step.
- Q: After a verified signature, manual or automatic accreditation? → A: Manual "Approve" in Notion to start with,
  automatic later (FR-032).
- Q: Compare the passport nationality with Billetweb's, or only display it? → A: Display only: never compared, never
  corrected, never blocking (FR-011).
- Q: Where do support alerts go? → A: E-mail to contact@wyd2027.org with full details, plus a one-line alert in
  #registrations linking to the Notion record (FR-023).
- Q: On the production test form, real Billetweb writes or dry run? → A: Dry run: the exact request is recorded in
  Notion and the automation log, nothing sent; Notion and support messages run for real (FR-026).
- Q: Which uploaded files are kept? → A: Only the file(s) of the attempt that settled the outcome; superseded attempts
  are deleted from the submission and never filed in Drive (FR-009, FR-028).
