<template>
  <div class="relative">
    <div
      v-if="previewUrl"
      class="space-y-2"
    >
      <img
        :src="previewUrl"
        :alt="tr('scanner_preview')"
        class="w-full rounded-lg border-2"
        :class="mrzVerified ? 'border-green-500' : 'border-transparent'"
      >
      <div class="flex flex-col gap-2 sm:flex-row">
        <button
          type="button"
          class="base-button flex-1"
          @click="send"
        >
          {{ tr('scanner_send') }}
        </button>
        <button
          type="button"
          class="white-button flex-1"
          @click="retake"
        >
          {{ tr('scanner_retake') }}
        </button>
      </div>
    </div>
    <div
      v-else
      class="space-y-2"
    >
      <div class="relative aspect-[3/4] overflow-hidden rounded-lg bg-black sm:aspect-[4/3]">
        <video
          ref="video"
          playsinline
          muted
          autoplay
          class="absolute inset-0 h-full w-full object-cover"
          aria-hidden="true"
        />
        <div
          ref="guide"
          class="pointer-events-none absolute left-1/2 top-1/2 aspect-[1.42] w-[90%] -translate-x-1/2 -translate-y-1/2 rounded-lg border-2 shadow-[0_0_0_100vmax_rgba(0,0,0,0.55)]"
          :class="guideColor"
          aria-hidden="true"
        >
          <!-- Outline of a passport identity page (ICAO TD3, 125 × 88 mm): photo on the left, the two lines of
               characters at the bottom. Shows the person how to place the page (staging test, 2026-11-28). -->
          <!-- The page sits inside a margin so the person leaves room around it: filling the frame edge to edge
               put the second line on the frame's edge and it was not read (staging test rc.5, 2026-11-28). -->
          <svg
            viewBox="-8 -7 141 102"
            preserveAspectRatio="none"
            class="h-full w-full drop-shadow-[0_0_1px_rgba(0,0,0,0.9)] transition-opacity duration-300"
            :class="mrzVerified ? 'text-green-400 opacity-90' : 'text-white opacity-60'"
          >
            <g
              fill="none"
              stroke="currentColor"
              stroke-width="0.6"
            >
              <rect
                x="0"
                y="0"
                width="125"
                height="88"
                rx="3"
                stroke-width="0.8"
              />
              <rect
                x="6"
                y="18"
                width="30"
                height="40"
                rx="2"
                stroke-dasharray="2 1.5"
              />
              <circle
                cx="21"
                cy="32"
                r="7"
              />
              <path d="M10 56 q11 -14 22 0" />
              <rect
                x="3"
                y="64"
                width="119"
                height="21"
                rx="1.5"
                stroke-dasharray="2 1.5"
              />
            </g>
            <g
              fill="currentColor"
              opacity="0.7"
            >
              <rect
                x="6"
                y="7"
                width="60"
                height="3"
                rx="1"
              />
              <rect
                v-for="row in 5"
                :key="row"
                x="42"
                :y="16 + (row - 1) * 9"
                :width="row % 2 ? 55 : 40"
                height="2.4"
                rx="1"
              />
            </g>
            <g
              fill="currentColor"
              font-family="ui-monospace, Menlo, monospace"
              font-size="5.2"
            >
              <text
                x="5"
                y="73"
                textLength="115"
                lengthAdjust="spacingAndGlyphs"
              >P&lt;XXX&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;</text>
              <text
                x="5"
                y="81"
                textLength="115"
                lengthAdjust="spacingAndGlyphs"
              >000000000&lt;0XXX0000000&lt;0000000&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;&lt;00</text>
            </g>
          </svg>
          <!-- Scan line sweeping the frame while the passport lines are being read: shows the person the scanner is
               working (idea from a bank's identity check, Luciano, 2026-12-04). Started and stopped by syncSweep. -->
          <div
            ref="sweep"
            class="absolute inset-y-0 left-0 w-full opacity-0"
          >
            <div class="absolute inset-y-1 -left-px w-0.5 rounded-full bg-sky-400 shadow-[0_0_8px_2px_rgba(56,189,248,0.7)]" />
          </div>
          <Transition
            enter-active-class="transition duration-200 ease-out motion-reduce:transition-none"
            enter-from-class="scale-50 opacity-0"
          >
            <div
              v-if="mrzVerified"
              class="absolute inset-0 flex items-center justify-center"
            >
              <svg
                viewBox="0 0 24 24"
                class="h-16 w-16 rounded-full bg-green-500 p-3 text-white shadow-lg"
              >
                <path
                  d="M5 12.5l4.5 4.5L19 7.5"
                  fill="none"
                  stroke="currentColor"
                  stroke-width="3"
                  stroke-linecap="round"
                  stroke-linejoin="round"
                />
              </svg>
            </div>
          </Transition>
        </div>
        <p
          class="absolute inset-x-3 top-3 mx-auto w-fit max-w-full rounded-md px-3 py-1.5 text-center text-sm font-semibold text-white shadow transition-colors duration-200"
          :class="bannerColor"
          role="status"
        >
          {{ tr(hint) }}
        </p>
      </div>
      <div class="flex flex-col gap-2 sm:flex-row">
        <button
          type="button"
          class="base-button flex-1"
          :disabled="!videoReady || isCapturing || mrzVerified"
          @click="capture()"
        >
          {{ tr('scanner_capture') }}
        </button>
        <button
          type="button"
          class="white-button flex-1"
          @click="$emit('cancel')"
        >
          {{ tr('scanner_cancel') }}
        </button>
      </div>
    </div>
    <aside
      v-if="debug"
      class="pointer-events-none absolute inset-x-1 top-1 max-w-sm rounded bg-black/80 p-1.5 font-mono text-xs leading-tight text-white"
    >
      <div>Video {{ debug.videoSize }} · Guide {{ debug.guideSize }}</div>
      <div>Glare {{ debug.glare }} · Laplacian {{ debug.blur }}</div>
      <div>OCR {{ debug.model }} · {{ debug.state }} · Ready {{ debug.readyTime }}</div>
      <div>Runs {{ debug.runs }} · Last {{ debug.duration }} · Capture {{ debug.captureTime }}</div>
      <div
        v-if="debug.error"
        class="break-all"
      >
        {{ debug.error }}
      </div>
      <div v-if="debug.result">
        {{ debug.result }}
      </div>
      <pre
        v-if="debug.text"
        class="whitespace-pre-wrap break-all"
        v-text="debug.text"
      />
    </aside>
  </div>
</template>

<script>
import { markRaw } from 'vue'
import passportText from './ccn_passport_i18n'
import { loadOcrWorker, onOcrError, passportOcrDebug, passportOcrModel, releaseOcrWorker } from './ccn_passport_ocr'
import { readLikelyPassportMrz, validTd3 } from './ccn_passport_mrz'
import { BLUR_MIN, GLARE_MAX, glareRatio, laplacianVariance } from './ccn_passport_quality'

const CAMERA_OPTIONS = {
  video: {
    facingMode: { ideal: 'environment' },
    width: { ideal: 1920 },
    height: { ideal: 1080 }
  },
  audio: false
}
const CAMERA_ERRORS = {
  NotAllowedError: 'scanner_permission',
  NotFoundError: 'scanner_no_camera',
  OverconstrainedError: 'scanner_no_camera'
}
const QUALITY_INTERVAL = 250
const OCR_INTERVAL = 500
const OCR_MIN_WIDTH = 1400
const MRZ_CONFIRMATION_WINDOW = 4000
const MRZ_HINT_DELAY = 6000
const OCR_TIMEOUT = 15000
// The tick and "Passport read!" stay on screen this long before the photo is sent, so the person sees the scan
// succeed instead of the viewfinder vanishing at once (Luciano, 2026-12-04).
const SUCCESS_PAUSE = 900
const SWEEP_MS = 1400

export default {
  name: 'CcnPassportViewfinder',
  props: {
    locale: { type: String, default: 'en' }
  },
  emits: ['captured', 'fallback', 'cancel'],
  data () {
    return {
      videoReady: false,
      isCapturing: false,
      mrzVerified: false,
      hint: 'scanner_starting',
      previewUrl: '',
      previewBlob: null,
      debug: null,
      runtime: markRaw({ session: null, worker: null, workerStarting: false, ocrPending: false, disposed: false })
    }
  },
  computed: {
    hintTone () {
      if (this.mrzVerified || this.hint === 'scanner_detected') return 'good'
      if (['scanner_move_closer', 'scanner_glare', 'scanner_hold_steady'].includes(this.hint)) return 'warn'

      return 'neutral'
    },
    guideColor () {
      return { good: 'border-green-500', warn: 'border-amber-400', neutral: 'border-gray-400' }[this.hintTone]
    },
    bannerColor () {
      return { good: 'bg-green-600/90', warn: 'bg-amber-600/90', neutral: 'bg-blue-900/85' }[this.hintTone]
    }
  },
  mounted () {
    document.addEventListener('visibilitychange', this.onVisibility)
    this.startCamera()
  },
  beforeUnmount () {
    this.runtime.disposed = true
    document.removeEventListener('visibilitychange', this.onVisibility)
    this.stopCamera()
    this.clearPreview()
    // The shared engine stays loaded for a retake; the passport step releases it once it is no longer needed.
    this.runtime.offOcrError?.()
  },
  methods: {
    tr (key) {
      if (key === 'scanner_show_mrz') {
        return String(this.locale || '').toLowerCase().startsWith('fr')
          ? 'Vérifiez que les deux lignes de caractères au bas de la page sont dans le cadre.'
          : 'Make sure the two lines of characters at the bottom of the page are inside the frame'
      }

      return passportText(this.locale, key)
    },
    async startCamera () {
      if (this.runtime.disposed) return
      if (document.hidden) return this.fallback('scanner_interrupted')
      if (!navigator.mediaDevices?.getUserMedia) return this.fallback('scanner_no_camera')

      const openedAt = passportOcrDebug ? performance.now() : null
      const canvas = document.createElement('canvas')
      const session = {
        canvas,
        context: canvas.getContext('2d', { willReadFrequently: true }),
        openedAt,
        lastAnalysis: -Infinity,
        lastOcr: -Infinity,
        firstOcr: null,
        runs: 0,
        lastLikely: null
      }

      this.runtime.session = session
      this.hint = 'scanner_starting'

      if (passportOcrDebug) {
        const { workerReady, workerFailed, workerReadyTime } = this.runtime

        this.debug = {
          model: passportOcrModel,
          state: workerFailed ? 'failed' : workerReady ? 'ready' : 'loading',
          error: this.runtime.workerError,
          videoSize: '—',
          guideSize: '—',
          glare: '—',
          blur: '—',
          readyTime: workerReadyTime ?? '—',
          captureTime: '—',
          runs: 0,
          duration: '—',
          result: '',
          text: ''
        }
      }

      try {
        if (!session.context) throw new Error('Canvas unavailable')

        const stream = await navigator.mediaDevices.getUserMedia(CAMERA_OPTIONS)

        if (this.runtime.session !== session) {
          stream.getTracks().forEach((track) => track.stop())

          return
        }

        session.stream = stream
        stream.getVideoTracks().forEach((track) => track.addEventListener('ended', () => {
          if (this.runtime.session === session) this.fallback('scanner_interrupted')
        }))

        const video = this.$refs.video

        video.srcObject = stream
        await video.play()

        if (this.runtime.session === session) {
          session.frame = requestAnimationFrame((time) => this.analyze(session, time))
          this.startWorker()
        }
      } catch (error) {
        if (this.runtime.session === session) this.fallback(CAMERA_ERRORS[error.name])
      }
    },
    async startWorker () {
      const runtime = this.runtime

      if (runtime.worker || runtime.workerStarting || runtime.workerFailed) return

      runtime.workerStarting = true
      runtime.offOcrError ??= onOcrError((error) => this.onWorkerError(error))

      try {
        // Usually already loading or ready: the passport step starts the shared engine when it is shown.
        const { worker, readyMs } = await loadOcrWorker()

        if (runtime.disposed || runtime.workerFailed) return

        runtime.worker = worker
        runtime.workerReady = true
        if (this.debug) {
          runtime.workerReadyTime = `${readyMs} ms`
          this.debug.readyTime = runtime.workerReadyTime
          this.debug.state = 'ready'
        }
      } catch (error) {
        this.onWorkerError(error)
      } finally {
        runtime.workerStarting = false
      }
    },
    onWorkerError (error) {
      const runtime = this.runtime

      if (runtime.workerFailed || runtime.disposed) return

      runtime.workerFailed = true
      runtime.workerReady = false
      runtime.worker = null
      releaseOcrWorker()

      if (this.debug) {
        runtime.workerError = String(error?.message || error || 'OCR worker failed').slice(0, 160)
        this.debug.state = 'failed'
        this.debug.error = runtime.workerError
      } else if (runtime.session && !this.isCapturing) {
        // Keep a manually captured photo available if OCR fails while showing its preview.
        this.fallback()
      }
    },
    syncSweep () {
      const runtime = this.runtime
      const element = this.$refs.sweep
      const active = Boolean(runtime.session) && runtime.workerReady && !runtime.workerFailed && !this.mrzVerified &&
        !this.isCapturing && !window.matchMedia?.('(prefers-reduced-motion: reduce)').matches

      if (active && !runtime.sweep && element?.animate) {
        runtime.sweep = element.animate([
          { transform: 'translateX(0)', opacity: 1 },
          { transform: 'translateX(100%)', opacity: 1 }
        ], { duration: SWEEP_MS, easing: 'ease-in-out', direction: 'alternate', iterations: Infinity })
      } else if (!active && runtime.sweep) {
        runtime.sweep.cancel()
        runtime.sweep = null
      }
    },
    stopCamera () {
      const session = this.runtime.session

      this.runtime.session = null
      this.videoReady = false
      this.syncSweep()

      if (!session) return

      cancelAnimationFrame(session.frame)
      session.stream?.getTracks().forEach((track) => track.stop())
      if (this.$refs.video) this.$refs.video.srcObject = null
    },
    onVisibility () {
      if (document.hidden && this.runtime.session) this.fallback('scanner_interrupted')
    },
    fallback (reason = 'scanner_unavailable') {
      this.stopCamera()
      this.$emit('fallback', reason)
    },
    guideRegion () {
      const video = this.$refs.video
      const display = video.getBoundingClientRect()
      const guide = this.$refs.guide.getBoundingClientRect()

      if (!display.width || !display.height || !guide.width || !guide.height) return null

      // Reverse the centered object-cover crop to map the visible guide to source video pixels.
      const scale = Math.max(display.width / video.videoWidth, display.height / video.videoHeight)

      return {
        x: (guide.left - display.left + (video.videoWidth * scale - display.width) / 2) / scale,
        y: (guide.top - display.top + (video.videoHeight * scale - display.height) / 2) / scale,
        width: guide.width / scale,
        height: guide.height / scale
      }
    },
    analyze (session, time) {
      if (this.runtime.session !== session || this.isCapturing || this.mrzVerified) return

      session.frame = requestAnimationFrame((nextTime) => this.analyze(session, nextTime))

      const video = this.$refs.video

      if (video.readyState < 2 || !video.videoWidth || !video.videoHeight ||
          time - session.lastAnalysis < QUALITY_INTERVAL) return

      try {
        const region = this.guideRegion()

        if (!region) return

        this.videoReady = true
        session.lastAnalysis = time
        this.syncSweep()

        const { x, y, width, height } = region
        const { canvas, context } = session
        const qualityWidth = Math.min(800, Math.round(width))
        const qualityHeight = Math.round(qualityWidth * height / width)

        if (canvas.width !== qualityWidth || canvas.height !== qualityHeight) {
          canvas.width = qualityWidth
          canvas.height = qualityHeight
        }

        context.drawImage(video, x, y, width, height, 0, 0, canvas.width, canvas.height)

        const image = context.getImageData(0, 0, canvas.width, canvas.height)
        const glare = glareRatio(image)
        const blur = laplacianVariance(image)
        const lastMrzSearch = session.lastLikely?.time ?? session.firstOcr

        if (this.debug) {
          this.debug.videoSize = `${video.videoWidth}×${video.videoHeight}`
          this.debug.guideSize = `${Math.round(width)}×${Math.round(height)}`
          this.debug.glare = `${(glare * 100).toFixed(1)}%`
          this.debug.blur = `${blur.toFixed(1)} (min ${BLUR_MIN})`
        }

        // Glare and blur are named first: they are the cause when the lines cannot be read (review, 2026-11-29).
        if (glare > GLARE_MAX) {
          this.hint = 'scanner_glare'
        } else if (blur < BLUR_MIN) {
          this.hint = 'scanner_hold_steady'
        } else if (session.lastLikely && time - session.lastLikely.time <= MRZ_CONFIRMATION_WINDOW) {
          // A first read looked like a passport; a second, matching read is awaited before sending.
          this.hint = 'scanner_detected'
        } else if (lastMrzSearch !== null && time - lastMrzSearch >= MRZ_HINT_DELAY) {
          this.hint = 'scanner_show_mrz'
        } else {
          this.hint = this.runtime.workerFailed ? 'scanner_move_closer' : 'scanner_looking'
        }

        if (this.runtime.workerReady && !this.runtime.ocrPending && time - session.lastOcr >= OCR_INTERVAL) {
          session.lastOcr = time
          session.firstOcr ??= time
          this.recognize(session, region, glare <= GLARE_MAX && blur >= BLUR_MIN)
        }
      } catch {
        this.fallback()
      }
    },
    ocrInput (photo, region) {
      // The band runs past the guide's bottom and sides into captureFrame's margin, so a second line lying on the
      // guide's edge is still read. The whole guide is no longer read: it took up to 9 s (staging test rc.5).
      const sourceTop = Math.max(0, Math.round(region.y - photo.top + region.height * 0.4))
      const sourceWidth = photo.canvas.width
      const sourceHeight = photo.canvas.height - sourceTop
      const input = document.createElement('canvas')

      input.width = Math.max(OCR_MIN_WIDTH, sourceWidth)
      input.height = Math.round(sourceHeight * input.width / sourceWidth)

      const context = input.getContext('2d', { willReadFrequently: true })

      context.drawImage(photo.canvas, 0, sourceTop, sourceWidth, sourceHeight, 0, 0, input.width, input.height)

      const image = context.getImageData(0, 0, input.width, input.height)
      const { data } = image
      let dark = 255
      let light = 0

      for (let i = 0; i < data.length; i += 4) {
        const gray = Math.round(0.299 * data[i] + 0.587 * data[i + 1] + 0.114 * data[i + 2])

        data[i] = gray
        dark = Math.min(dark, gray)
        light = Math.max(light, gray)
      }

      const scale = light > dark ? 255 / (light - dark) : 0

      for (let i = 0; i < data.length; i += 4) {
        data[i] = data[i + 1] = data[i + 2] = (data[i] - dark) * scale
      }

      context.putImageData(image, 0, 0)

      return input
    },
    async recognize (session, region, goodQuality) {
      this.runtime.ocrPending = true
      session.runs++

      const started = performance.now()

      if (this.debug) {
        this.debug.state = 'running'
        this.debug.runs = session.runs
      }

      let photo
      let data

      try {
        photo = this.captureFrame(region)

        const input = this.ocrInput(photo, region)

        data = await this.readWithTimeout(input)
      } catch (error) {
        this.runtime.ocrPending = false
        if (this.debug && this.runtime.workerReady) this.debug.state = 'ready'

        // Only the engine's own failure (or a hung read) disables the scanner; a bad frame is skipped (review).
        if (error?.engine) this.onWorkerError(error.cause || error)

        return
      }

      try {
        if (this.runtime.session !== session || this.runtime.workerFailed) return

        const time = performance.now()
        const strict = validTd3(data.text)
        const evidence = readLikelyPassportMrz(data.text)
        const likely = evidence?.likely === true

        if (this.debug) {
          const checks = evidence?.passed.join(', ') || 'none'

          this.debug.duration = `${Math.round(time - started)} ms`
          this.debug.result = `validTd3 ${strict.valid} · likely ${likely} · passed ${checks}`
          this.debug.text = data.text.trim().split(/\r\n?|\n/).filter((line) => line.trim())
            .slice(-3).map((line) => line.trim().slice(0, 60)).join('\n')
        }

        if (this.isCapturing || (!strict.valid && !likely)) return

        const previous = session.lastLikely
        // Birth and expiry dates identify the passport across two reads; the document number is often misread.
        const key = evidence?.key

        if (!strict.valid) {
          session.lastLikely = { time, key, goodQuality, photo: photo.canvas }

          if (!previous || time - previous.time > MRZ_CONFIRMATION_WINDOW ||
              (key && previous.key && key !== previous.key)) return
        }

        const preferred = !strict.valid && !goodQuality && previous?.goodQuality ? previous.photo : photo.canvas

        this.mrzVerified = true
        this.hint = 'scanner_read'
        this.syncSweep()
        // Freeze the last frame under the tick while it shows; the camera is stopped by capture().
        this.$refs.video?.pause()

        if (!passportOcrDebug) {
          await new Promise((resolve) => setTimeout(resolve, SUCCESS_PAUSE))

          if (this.runtime.session !== session) return
        }

        await this.capture(preferred, { send: true })
      } catch {
        if (this.debug && this.runtime.session === session) {
          this.debug.duration = `${Math.round(performance.now() - started)} ms`
        }
      } finally {
        this.runtime.ocrPending = false
        if (this.debug && this.runtime.workerReady) this.debug.state = 'ready'
      }
    },
    async readWithTimeout (input) {
      let timer

      try {
        const result = await Promise.race([
          this.runtime.worker.recognize(input).catch((cause) => { throw Object.assign(new Error('OCR failed'), { engine: true, cause }) }),
          new Promise((resolve, reject) => {
            timer = setTimeout(() => reject(Object.assign(new Error('OCR timed out'), { engine: true })), OCR_TIMEOUT)
          })
        ])

        return result.data
      } finally {
        clearTimeout(timer)
      }
    },
    captureFrame ({ x, y, width, height }) {
      const video = this.$refs.video
      const left = Math.max(0, Math.floor(x - width * 0.06))
      const top = Math.max(0, Math.floor(y - height * 0.08))
      const right = Math.min(video.videoWidth, Math.ceil(x + width * 1.06))
      const bottom = Math.min(video.videoHeight, Math.ceil(y + height * 1.08))
      const canvas = document.createElement('canvas')

      canvas.width = right - left
      canvas.height = bottom - top
      canvas.getContext('2d').drawImage(video, left, top, canvas.width, canvas.height,
        0, 0, canvas.width, canvas.height)

      return { canvas, left, top }
    },
    async capture (photo, { send = false } = {}) {
      const session = this.runtime.session

      if (!session || this.isCapturing || !this.videoReady) return

      this.isCapturing = true

      try {
        const captureMs = this.debug ? Math.round(performance.now() - session.openedAt) : null
        const canvas = photo || this.captureFrame(this.guideRegion()).canvas
        const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.92))

        if (this.runtime.session !== session) return
        if (!blob || blob.type !== 'image/jpeg') throw new Error('JPEG capture failed')

        if (this.debug) this.debug.captureTime = `${captureMs} ms`
        this.stopCamera()

        // An automatic capture has already read the passport lines: send it at once, no preview (Luciano,
        // 2026-11-29). A manual capture keeps the preview so the person can check it before sending; so does the
        // debug mode, whose readout would otherwise vanish with the viewfinder.
        if (send && !passportOcrDebug) return this.$emit('captured', blob)

        this.previewUrl = URL.createObjectURL(blob)
        this.previewBlob = blob
      } catch {
        if (this.runtime.session === session) this.fallback()
      } finally {
        this.isCapturing = false
      }
    },
    clearPreview () {
      if (this.previewUrl) URL.revokeObjectURL(this.previewUrl)
      this.previewUrl = ''
      this.previewBlob = null
    },
    retake () {
      this.clearPreview()
      this.mrzVerified = false

      if (this.runtime.workerFailed && !passportOcrDebug) return this.fallback()

      this.$nextTick(this.startCamera)
    },
    send () {
      if (!this.previewBlob) return

      const blob = this.previewBlob

      this.stopCamera()
      this.clearPreview()
      this.$emit('captured', blob)
    }
  }
}
</script>
