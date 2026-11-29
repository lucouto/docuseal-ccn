# Tasks: 005 live passport viewfinder

Implementation by Codex CLI in a worktree (Luciano: "use Codex as much as possible"); Claude reviews, builds, runs CI,
deploys to staging. Server untouched.

- [ ] T001 Dependency: `tesseract.js` pinned in package.json; worker, core (wasm) and `eng` fast traineddata emitted or
      copied as self-hosted assets (no CDN); lazy-loaded on the passport step only; CCN-CHANGES.md row with licences
- [x] T002 `app/javascript/submission_form/ccn_passport_mrz.js` — pure functions: TD3 normalisation (OCR confusions
      O/0, I/1, B/8 in numeric positions), parse, ICAO 9303 check digits (7-3-1), validity; Node unit tests
      (`node --test spec/javascript/ccn_passport_mrz.test.mjs`)
- [x] T003 `app/javascript/submission_form/ccn_passport_quality.js` — glare ratio and Laplacian variance on an ImageData
      region, thresholds configurable; Node unit tests on synthetic images
- [x] T004 `app/javascript/submission_form/ccn_passport_viewfinder.vue` — getUserMedia (environment, 1920×1080 ideal),
      inline video, overlay with 1.42:1 frame, analysis loop (~4/s quality, MRZ OCR in a worker at ≤ 2/s on the
      bottom band of the frame), hints, green frame, auto-capture after a valid MRZ (+ 2 consecutive good frames),
      manual capture, preview (retake / send), camera release (unmount, visibilitychange, after capture), errors →
      emit `fallback`
- [x] T005 `ccn_passport_step.vue` — "Scan my passport" primary when `navigator.mediaDevices?.getUserMedia` exists;
      emits the captured JPEG into the existing upload path; 004 buttons kept; texts FR/EN in `ccn_passport_i18n.js`
- [x] T006 ESLint clean; `bin/shakapacker` build succeeds locally; bundle of the submission form not inflated (detection
      chunk lazy)
- [x] T007 Review (Claude), CI green, tag `3.2.4-ccn.10-rc.N`, staging deploy, real-device runs (iPhone, Android,
      desktop with webcam): SC-001, SC-002
      — iPhone Safari passed on rc.7 (2026-11-29): auto-capture after 4 reads, ~0.5 s per read. Android passed on rc.10 (2026-11-29);
      since rc.8: phone = scan + choose a file; desktop = choose a file + QR code (Luciano 2026-11-29).
