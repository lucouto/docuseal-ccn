# Feature Specification: Live passport viewfinder with MRZ detection

**Feature Branch**: `ccn` (spec directory `005-passport-viewfinder`) · **Created**: 2026-11-28 · **Status**: Draft

**Input**: Luciano, 2026-11-28, after the 004 staging tests: "the solution for live passport detection instead of
simply the camera, with a frame that detects in real time whether it is a passport or not" — yes, staging first before
production; use Codex as much as possible.

Builds on 004 (`specs/004-passport-verification`): the server side, the reading by Azure Document Intelligence, the
comparison, corrections and every outcome stay exactly as they are. 005 only changes **how the photo is taken** on the
signing page.

## User Scenarios & Testing

### User Story 1 — Scan the passport in a live frame (P1)

On the passport step the person taps "Scan my passport". The rear camera opens inside the page with a passport-shaped
frame. While they hold the identity page in the frame, the page tells them what to fix ("move closer", "glare — tilt
the passport", "hold still"). As soon as the two machine-readable lines at the bottom of the page are read with valid
check digits, the frame turns green and the photo is taken and sent automatically. The rest is the 004 flow.

**Independent test**: on staging, a phone pointed at a specimen passport captures automatically within a few seconds;
pointed at another document (ID card, book), it never captures automatically.

**Acceptance**:
1. Given the camera is allowed, when a passport identity page is held in the frame with its MRZ readable, then the frame
   turns green, the image is captured and uploaded once, and the step shows "Reading your passport…" (004).
2. Given a document without a valid passport MRZ (two lines of 44 characters with valid check digits), it is never
   captured automatically.
3. Given glare or blur in the frame, a live hint is shown; it disappears when the image improves.
4. A "Take the photo now" button stays available (manual capture) and a preview lets the person retake or send.

### User Story 2 — Always a way out (P1)

If the camera cannot open (permission refused, no camera, unsupported browser, desktop without camera) or the person
prefers it, the 004 buttons remain: the phone's own camera app and "Choose a photo or PDF", and the QR code on desktop.

Two ways in (Luciano, 2026-11-29): on a phone, "Scan my passport" and "Choose a photo or PDF" (the picker also offers
the camera; the separate "Take a photo" button is removed); on a computer, "Choose a photo or PDF" and the QR code to
continue on the phone — no webcam scan. The QR code carries `ccn_scan=1`: the phone opens straight into the live scan,
and the computer's page follows the outcome (it polls every 5 s).
On a computer the two ways are laid out as two side-by-side cards with "or" between them (mock-up A, Luciano
2026-11-29): "With my phone" (recommended, QR code) and "From this computer" (choose a file).
An automatic capture (passport lines read) is sent at once, without the preview; a manual capture ("Take the photo
now") keeps the preview with Send / Retake (Luciano, 2026-11-29).

**Acceptance**: camera refused → a clear message and the 004 buttons, no dead end; the viewfinder never blocks the step.

### Edge cases

- Very old phones / slow devices: detection throttled; manual capture always available.
- iOS Safari: video inline (`playsinline`, `muted`, `autoplay`), camera stopped when leaving the step or the page.
- The camera stream is never recorded or uploaded; only the captured still image is sent (as today).
- Assets for the detection (OCR engine, language data) are served by DocuSeal itself, never from a third-party CDN.

## Requirements

- **FR-001**: A live viewfinder (rear camera, passport-proportioned guide frame 1.42:1) on the 004 passport step,
  offered first when the device has a camera; the 004 capture options stay available.
- **FR-002**: Real-time hints for distance/framing, glare (share of over-exposed pixels in the frame) and blur
  (Laplacian variance), with tunable thresholds.
- **FR-003**: Passport detection in the browser by reading the MRZ (TD3: two lines × 44 characters) and validating its
  check digits (document number, birth date, expiry, composite); only a valid MRZ triggers automatic capture.
- **FR-004**: Automatic capture of the frame region (with margin) at full video resolution as JPEG, uploaded through the
  existing 004 endpoint; manual capture button and retake/send preview.
- **FR-005**: The detection runs on the device; nothing but the final still image leaves it. No new server endpoint.
- **FR-006**: The detection code and data are loaded only on the passport step, self-hosted, pinned versions, licences
  compatible with AGPL (recorded in CCN-CHANGES.md).
- **FR-007**: Camera released when the step is left, the tab hidden, or the capture done.
- **FR-008**: Texts in French and English (004 dictionary).

## Success Criteria

- **SC-001**: On a recent iPhone and Android, a specimen passport is captured automatically in under 10 s in normal light.
- **SC-002**: 0 automatic captures on 10 non-passport documents.
- **SC-003**: The share of "unreadable" readings on staging drops compared with 004's native capture (same people).

## Assumptions

- tesseract.js (Apache-2.0) with self-hosted `eng` fast data restricted to `A–Z 0–9 <` is accurate enough on the MRZ
  of a passport filling the frame at 1080p; if not, the MRZ detection is relaxed to "two dense lines with `<` fillers"
  + manual capture, and Azure remains the judge.
- Staging first; production only on Luciano's explicit go, together with or after 004.
