<template>
  <div>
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
        />
      </div>
      <p
        class="min-h-6 text-sm"
        role="status"
      >
        {{ tr(hint) }}
      </p>
      <div class="flex flex-col gap-2 sm:flex-row">
        <button
          type="button"
          class="base-button flex-1"
          :disabled="!videoReady || isCapturing"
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
  </div>
</template>

<script>
/* global __PASSPORT_OCR_PATH__ */
import { markRaw } from 'vue'
import passportText from './ccn_passport_i18n'
import { validTd3 } from './ccn_passport_mrz'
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
      runtime: markRaw({ session: null, worker: null, workerStarting: false, ocrPending: false, disposed: false })
    }
  },
  computed: {
    guideColor () {
      if (this.mrzVerified) return 'border-green-500'
      if (['scanner_move_closer', 'scanner_glare', 'scanner_hold_steady'].includes(this.hint)) return 'border-amber-400'

      return 'border-gray-400'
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
    this.runtime.worker?.terminate()
  },
  methods: {
    tr (key) {
      return passportText(this.locale, key)
    },
    async startCamera () {
      if (this.runtime.disposed) return
      if (document.hidden) return this.fallback('scanner_interrupted')
      if (!navigator.mediaDevices?.getUserMedia) return this.fallback('scanner_no_camera')

      const canvas = document.createElement('canvas')
      const session = {
        canvas,
        context: canvas.getContext('2d', { willReadFrequently: true }),
        lastAnalysis: -Infinity,
        lastOcr: -Infinity,
        goodFrames: 0,
        mrzMissing: false
      }

      this.runtime.session = session
      this.hint = 'scanner_starting'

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

      if (runtime.worker || runtime.workerStarting) return

      runtime.workerStarting = true

      try {
        const { createWorker, OEM, PSM } = await import(/* webpackChunkName: "passport-ocr" */ 'tesseract.js')

        if (runtime.disposed) return

        // The legacy engine reads repeated MRZ fillers more reliably with the bundled English model.
        const worker = await createWorker('eng', OEM.TESSERACT_ONLY, {
          workerPath: `${__PASSPORT_OCR_PATH__}worker.min.js`,
          corePath: __PASSPORT_OCR_PATH__,
          langPath: __PASSPORT_OCR_PATH__,
          workerBlobURL: false,
          errorHandler: () => this.onWorkerError()
        })

        if (runtime.disposed || runtime.workerFailed) {
          await worker.terminate()

          return
        }

        runtime.worker = worker
        worker.worker.onerror = () => this.onWorkerError()
        await worker.setParameters({
          tessedit_char_whitelist: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789<',
          tessedit_pageseg_mode: PSM.SINGLE_BLOCK
        })
        runtime.workerReady = !runtime.workerFailed
      } catch {
        this.onWorkerError()
      } finally {
        runtime.workerStarting = false
      }
    },
    onWorkerError () {
      const runtime = this.runtime

      if (runtime.workerFailed || runtime.disposed) return

      runtime.workerFailed = true
      runtime.workerReady = false
      runtime.worker?.terminate()
      runtime.worker = null

      // Keep a manually captured photo available even if OCR fails while showing its preview.
      if (runtime.session && !this.isCapturing) this.fallback()
    },
    stopCamera () {
      const session = this.runtime.session

      this.runtime.session = null
      this.videoReady = false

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
      if (this.runtime.session !== session || this.isCapturing) return

      session.frame = requestAnimationFrame((nextTime) => this.analyze(session, nextTime))

      const video = this.$refs.video

      if (video.readyState < 2 || !video.videoWidth || time - session.lastAnalysis < QUALITY_INTERVAL) return

      try {
        const region = this.guideRegion()

        if (!region) return

        this.videoReady = true
        session.lastAnalysis = time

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

        if (glareRatio(image) > GLARE_MAX) {
          this.hint = 'scanner_glare'
        } else if (laplacianVariance(image) < BLUR_MIN) {
          this.hint = 'scanner_hold_steady'
        } else {
          this.hint = session.mrzMissing ? 'scanner_move_closer' : 'scanner_looking'
          session.goodFrames++

          if (session.goodFrames >= 2 && this.runtime.workerReady && !this.runtime.ocrPending &&
              time - session.lastOcr >= OCR_INTERVAL) {
            session.lastOcr = time
            this.recognize(session, region)
          }

          return
        }

        session.goodFrames = 0
      } catch {
        this.fallback()
      }
    },
    async recognize (session, region) {
      this.runtime.ocrPending = true

      try {
        const { canvas: photo, left, top } = this.captureFrame(region)
        const band = document.createElement('canvas')
        const bandHeight = Math.round(region.height * 0.3)

        band.width = Math.round(region.width)
        band.height = bandHeight
        band.getContext('2d').drawImage(photo, region.x - left, region.y - top + region.height - bandHeight,
          region.width, bandHeight, 0, 0, band.width, band.height)

        const { data } = await this.runtime.worker.recognize(band)

        if (this.runtime.session !== session || this.isCapturing) return
        if (!validTd3(data.text).valid) {
          session.mrzMissing = true

          return
        }

        this.mrzVerified = true
        await this.capture(photo)
      } catch {
        this.onWorkerError()
      } finally {
        this.runtime.ocrPending = false
      }
    },
    captureFrame ({ x, y, width, height }) {
      const video = this.$refs.video
      const left = Math.max(0, Math.floor(x - width * 0.05))
      const top = Math.max(0, Math.floor(y - height * 0.05))
      const right = Math.min(video.videoWidth, Math.ceil(x + width * 1.05))
      const bottom = Math.min(video.videoHeight, Math.ceil(y + height * 1.05))
      const canvas = document.createElement('canvas')

      canvas.width = right - left
      canvas.height = bottom - top
      canvas.getContext('2d').drawImage(video, left, top, canvas.width, canvas.height,
        0, 0, canvas.width, canvas.height)

      return { canvas, left, top }
    },
    async capture (photo) {
      const session = this.runtime.session

      if (!session || this.isCapturing || !this.videoReady) return

      this.isCapturing = true

      try {
        const canvas = photo || this.captureFrame(this.guideRegion()).canvas
        const blob = await new Promise((resolve) => canvas.toBlob(resolve, 'image/jpeg', 0.92))

        if (this.runtime.session !== session) return
        if (!blob || blob.type !== 'image/jpeg') throw new Error('JPEG capture failed')

        this.previewUrl = URL.createObjectURL(blob)
        this.previewBlob = blob
        this.stopCamera()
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

      if (this.runtime.workerFailed) return this.fallback()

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
