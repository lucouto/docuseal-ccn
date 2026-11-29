/* global __PASSPORT_OCR_PATH__ */
// CCN fork — 005 passport viewfinder: one OCR engine per page, shared by the passport step and the viewfinder.
// The step starts loading it as soon as it is shown on a phone, so the download (a few MB) and the slow first
// recognition are paid before the camera opens (production test, 2026-11-29: ~40 s from opening to capture).
let pending = null
const listeners = new Set()

// A worker that dies is dropped from the cache even when no viewfinder is listening (review, 2026-11-29).
function notify (error) {
  releaseOcrWorker()
  listeners.forEach((listener) => listener(error))
}

async function create () {
  const { createWorker, OEM, PSM } = await import(/* webpackChunkName: "passport-ocr" */ 'tesseract.js')

  // The legacy engine reads repeated MRZ fillers more reliably with the bundled English model.
  const worker = await createWorker('eng', OEM.TESSERACT_ONLY, {
    workerPath: `${__PASSPORT_OCR_PATH__}worker.min.js`,
    corePath: __PASSPORT_OCR_PATH__,
    langPath: __PASSPORT_OCR_PATH__,
    workerBlobURL: false,
    errorHandler: notify
  })

  worker.worker.onerror = notify

  try {
    await worker.setParameters({
      tessedit_char_whitelist: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789<',
      tessedit_pageseg_mode: PSM.SINGLE_BLOCK
    })

    // The engine's first recognition is slow (15 s on an iPhone, staging test rc.5): pay it on a blank image.
    const blank = document.createElement('canvas')

    blank.width = 64
    blank.height = 16
    await worker.recognize(blank)
  } catch (error) {
    // Never leave a half-started worker behind (review).
    await worker.terminate().catch(() => {})

    throw error
  }

  return worker
}

// Resolves with the ready engine; a failed load is forgotten so the next call tries again.
export function loadOcrWorker () {
  if (!pending) {
    const attempt = create().catch((error) => {
      // Only forget this attempt, never a newer one started after a release (review).
      if (pending === attempt) pending = null

      throw error
    })

    pending = attempt
  }

  return pending
}

export function onOcrError (listener) {
  listeners.add(listener)

  return () => listeners.delete(listener)
}

// Stops the engine (after a failure, or once the passport step no longer needs it); the next load starts afresh.
export function releaseOcrWorker () {
  const current = pending

  pending = null
  current?.then((worker) => worker.terminate(), () => {})
}
