<template>
  <div class="ccn-passport-step">
    <label class="label text-xl sm:text-2xl py-0 mb-2 sm:mb-3.5 field-name-label">
      {{ field.title || tr('title') }}
    </label>
    <div
      v-if="state === 'loading' || state === 'reading'"
      class="flex flex-col items-center space-y-2 py-6"
    >
      <IconInnerShadowTop
        width="40"
        class="animate-spin h-10"
        aria-hidden="true"
      />
      <span v-if="state === 'reading'">{{ tr('reading') }}</span>
    </div>
    <div
      v-else-if="isSettled"
      class="px-1 py-4 flex items-center space-x-2"
    >
      <IconCircleCheck
        :width="28"
        :height="28"
        class="flex-none text-green-600"
        aria-hidden="true"
      />
      <span>{{ payload.outcome === 'unverified_pass' ? serverMessage : tr(state) }}</span>
    </div>
    <div v-else-if="state === 'corrections_proposed'">
      <p class="px-1 mb-3">
        {{ tr('corrections_intro') }}
      </p>
      <table class="table table-compact w-full mb-4">
        <thead>
          <tr>
            <th />
            <th>{{ tr('form_value') }}</th>
            <th>{{ tr('passport_value') }}</th>
          </tr>
        </thead>
        <tbody>
          <tr
            v-for="row in differences"
            :key="row.field"
          >
            <td class="font-medium">
              {{ row.label || row.field }}
            </td>
            <td class="line-through opacity-70">
              {{ formatValue(row.form_value) || '—' }}
            </td>
            <td class="font-semibold">
              {{ formatValue(row.passport_value) }}
            </td>
          </tr>
        </tbody>
      </table>
      <div class="flex flex-col sm:flex-row gap-2">
        <button
          type="button"
          class="base-button flex-1"
          :disabled="isSending"
          @click="decide('accept')"
        >
          {{ tr('accept') }}
        </button>
        <button
          type="button"
          class="white-button flex-1"
          :disabled="isSending"
          @click="decide('refuse')"
        >
          {{ tr('refuse') }}
        </button>
      </div>
    </div>
    <div
      v-else-if="isFinalBlock"
      class="px-1 py-4"
      role="alert"
    >
      {{ serverMessage }}
    </div>
    <div v-else>
      <div
        v-if="notice"
        class="alert mb-3"
        role="status"
      >
        {{ notice }}
      </div>
      <div
        v-if="scannerNotice"
        class="alert mb-3"
        role="status"
      >
        {{ scannerNotice }}
      </div>
      <p class="px-1 mb-3 field-description-text">
        {{ field.description || tr('guidance') }}
      </p>
      <input
        ref="fileInput"
        type="file"
        class="hidden"
        accept="image/*,application/pdf"
        multiple
        @change="onFiles"
      >
      <component
        :is="viewfinder"
        v-if="viewfinder"
        :locale="locale"
        @captured="onCaptured"
        @fallback="onScannerFallback"
        @cancel="viewfinder = null"
      />
      <div
        v-if="isTouch"
        v-show="!viewfinder"
        class="flex flex-col gap-2"
      >
        <button
          v-if="canScan"
          type="button"
          class="base-button w-full"
          :disabled="isSending || openingViewfinder"
          @click="openViewfinder"
        >
          {{ tr(openingViewfinder ? 'scanner_starting' : 'scan_passport') }}
        </button>
        <button
          type="button"
          :class="canScan ? 'white-button w-full' : 'base-button w-full'"
          :disabled="isSending"
          @click="$refs.fileInput.click()"
        >
          {{ tr('choose_file') }}
        </button>
        <span class="text-sm opacity-70 px-1">{{ tr('max_size') }}</span>
      </div>
      <!-- Computer: two side-by-side choices, phone or file (mock-up A, Luciano 2026-11-29). -->
      <div
        v-else
        class="grid grid-cols-1 gap-3 md:grid-cols-[1fr_auto_1fr]"
      >
        <div class="flex min-w-0 flex-col gap-3 rounded-xl border border-base-300 bg-base-200 p-4">
          <div class="flex items-center gap-2 font-semibold">
            <IconDeviceMobile
              class="h-6 w-6 flex-none"
              aria-hidden="true"
            />
            <span>{{ tr('with_phone') }}</span>
            <span class="ml-auto rounded-full bg-base-content px-2 py-0.5 text-xs font-bold uppercase text-base-100">
              {{ tr('recommended') }}
            </span>
          </div>
          <div class="flex items-center gap-3">
            <canvas
              ref="qrCanvas"
              class="flex-none"
              width="132"
              height="132"
            />
            <span class="text-sm">{{ tr('with_phone_hint') }}</span>
          </div>
        </div>
        <span class="self-center justify-self-center text-xs font-bold uppercase opacity-60">{{ tr('or') }}</span>
        <div class="flex min-w-0 flex-col gap-3 rounded-xl border border-base-300 p-4">
          <div class="flex items-center gap-2 font-semibold">
            <IconDeviceLaptop
              class="h-6 w-6 flex-none"
              aria-hidden="true"
            />
            <span>{{ tr('from_computer') }}</span>
          </div>
          <span class="text-sm">{{ tr('from_computer_hint') }}</span>
          <button
            type="button"
            class="white-button w-full"
            :disabled="isSending"
            @click="$refs.fileInput.click()"
          >
            <IconUpload
              class="h-5 w-5"
              aria-hidden="true"
            />
            {{ tr('choose_file_short') }}
          </button>
          <span class="text-sm opacity-70">{{ tr('max_size') }}</span>
        </div>
      </div>
    </div>
  </div>
</template>

<script>
import { IconInnerShadowTop, IconCircleCheck, IconDeviceMobile, IconDeviceLaptop, IconUpload } from '@tabler/icons-vue'
import { markRaw } from 'vue'
import passportText from './ccn_passport_i18n'

// CCN fork — 004 passport verification (specs/004-passport-verification, contracts/signer-api.md). The server holds
// the state; this component only shows it. It posts no form value: the verification field is read-only and only the
// server's complete_verification event satisfies upstream's completion gate (research V6, W5).
const SETTLED = ['verified', 'corrected', 'staff_validated']
const SCAN_PARAM = 'ccn_scan'

// After the passport is settled the form moves on to the signature and this step unmounts. The person may sign on the
// other device (phone via the QR code, or back on the computer); this page must then follow, or a signature drawn here
// fails with upstream's misleading "too small or simple" alert (staging and production tests, 2026-11-29). One watcher per page, outliving
// the step: it reloads on form_completed, and stops once this page completes the form itself.
let completionWatch = null

const WATCH_INTERVAL = 5000
const WATCH_LIMIT = 2 * 60 * 60 * 1000 / WATCH_INTERVAL // two hours of visible ticks, then stop (review)
const RELOAD_CONFIRM_DELAY = 4000

function watchCompletion (url, fetchOptions, root) {
  if (completionWatch) return

  const completedHere = () => !!root.getElementById?.('form_completed')
  let ticks = 0
  let reloading = false

  completionWatch = setInterval(async () => {
    if (completedHere() || ticks >= WATCH_LIMIT) return clearInterval(completionWatch)
    if (document.hidden || reloading) return

    ticks++

    try {
      const resp = await fetch(url, { ...fetchOptions })

      if (resp.ok) return

      const data = await resp.json().catch(() => ({}))

      if (data.code !== 'form_completed' || completedHere()) return

      // This page may be completing the form itself, its answer not yet shown: wait, then reload only if this page
      // still shows the signature step (review).
      reloading = true
      setTimeout(() => {
        clearInterval(completionWatch)
        if (!completedHere()) window.location.reload()
      }, RELOAD_CONFIRM_DELAY)
    } catch {
      // A network error: try again at the next tick.
    }
  }, WATCH_INTERVAL)
}

const FINAL_REASONS = ['refused', 'expired', 'too_young', 'other_person', 'attempts_exhausted', 'needs_review']

export default {
  name: 'CcnPassportStep',
  components: { IconInnerShadowTop, IconCircleCheck, IconDeviceMobile, IconDeviceLaptop, IconUpload },
  inject: ['baseUrl'],
  props: {
    field: { type: Object, required: true },
    submitterSlug: { type: String, required: true },
    locale: { type: String, required: false, default: 'en' },
    fetchOptions: { type: Object, required: false, default: () => ({}) },
    modelValue: { type: String, required: false, default: '' }
  },
  emits: ['submit', 'update:model-value'],
  data () {
    return {
      state: 'loading',
      payload: {},
      isSending: false,
      notice: '',
      pollTimer: null,
      errorDelay: 0,
      viewfinder: null,
      openingViewfinder: false,
      scannerNotice: '',
      autoScan: false,
      ocrModule: null
    }
  },
  computed: {
    isTouch () {
      return window.matchMedia?.('(pointer: coarse)').matches || 'ontouchstart' in window
    },
    // Two ways in (Luciano, 2026-11-29): on a phone, the live scan and "choose a photo or PDF" (whose picker also offers
    // the camera); on a computer, "choose a photo or PDF" and the QR code to continue on the phone — no webcam scan.
    canScan () {
      return this.isTouch && typeof navigator.mediaDevices?.getUserMedia === 'function'
    },
    isSettled () {
      return SETTLED.includes(this.state)
    },
    isFinalBlock () {
      return this.state === 'blocked' && FINAL_REASONS.includes(this.payload.blocked_reason)
    },
    differences () {
      return (this.payload.comparison || []).filter((row) => row.status === 'differs')
    },
    serverMessage () {
      return this.payload.message || this.tr('team_informed')
    },
    lang () {
      return String(this.locale || 'en').toLowerCase().startsWith('fr') ? 'fr' : 'en'
    }
  },
  mounted () {
    // Opened from the computer's QR code: go straight to the live scan (Luciano, 2026-11-29). The parameter is dropped
    // so that a reload of this page shows the step's buttons instead of reopening the camera.
    const params = new URLSearchParams(window.location.search)

    if (params.get(SCAN_PARAM) === '1') {
      this.autoScan = this.canScan
      params.delete(SCAN_PARAM)
      const query = params.toString()

      window.history.replaceState(window.history.state, '', `${window.location.pathname}${query ? `?${query}` : ''}${window.location.hash}`)
    }

    this.refresh()
  },
  beforeUnmount () {
    clearTimeout(this.pollTimer)
    this.releaseOcr()
  },
  methods: {
    tr (key, params) {
      return passportText(this.locale, key, params)
    },
    url (path = '') {
      return `${this.baseUrl}/api/ccn/passport_verification${path}`
    },
    query () {
      return new URLSearchParams({ submitter_slug: this.submitterSlug, field_uuid: this.field.uuid, locale: this.lang })
    },
    async refresh () {
      clearTimeout(this.pollTimer)

      try {
        const resp = await fetch(`${this.url()}?${this.query()}`, { ...this.fetchOptions })
        const data = await resp.json()

        if (!resp.ok) {
          // Signed on the phone after scanning the QR code: show the completed form here too.
          if (data.code === 'form_completed') return window.location.reload()

          return this.retryLater(data.error)
        }

        this.errorDelay = 0
        this.apply(data)
      } catch (e) {
        this.retryLater()
      }
    },
    // A network error must not stop the watching for good (review C): retry with a growing delay.
    retryLater (message) {
      const wasReading = this.state === 'reading'

      this.notice = message || this.tr('error')
      if (!wasReading) this.state = 'pending'

      if (wasReading || !this.isTouch) {
        this.errorDelay = Math.min(30000, (this.errorDelay || 2000) * 2)
        this.pollTimer = setTimeout(this.refresh, this.errorDelay)
      }
    },
    apply (data) {
      const previous = this.state

      // Corrections accepted on the other device: reload so the read-only values and the preview show them (R12).
      if (data.state === 'corrected' && !['loading', 'corrected'].includes(previous)) return window.location.reload()

      this.payload = data
      this.state = data.state
      this.notice = this.noticeFor(data)

      // On a phone, load the passport reader while the person reads the step (production test, 2026-11-29); free it
      // once the step no longer needs a scan.
      if (this.canScan && data.state === 'pending') {
        this.preloadOcr()
      } else if (SETTLED.includes(data.state) || this.isFinalBlock) {
        this.releaseOcr()
      }

      // Only the first answer decides: the camera must not open later, unasked, when the state comes back to pending.
      if (this.autoScan) {
        this.autoScan = false
        if (data.state === 'pending') this.openViewfinder()
      }

      if (data.state === 'reading') {
        this.pollTimer = setTimeout(this.refresh, 2000)
      } else if (SETTLED.includes(data.state)) {
        watchCompletion(`${this.url()}?${this.query()}`, this.fetchOptions, this.$el.getRootNode())
        this.$emit('update:model-value', data.state)
        this.$emit('submit')
      } else if (!this.isTouch && !this.isFinalBlock) {
        this.$nextTick(this.renderQr)
        // The person may continue on the phone (QR code): keep watching so this page follows (staging test, 2026-11-28).
        this.pollTimer = setTimeout(this.refresh, 5000)
      }
    },
    noticeFor (data) {
      if (data.state === 'blocked' && data.blocked_reason === 'unreadable' && data.last_outcome === 'not_passport') {
        return `${this.tr('not_passport')} ${this.tr('team_informed')}`
      } else if (data.state === 'blocked' && data.blocked_reason === 'unreadable') {
        return `${this.retakeNotice(data.comparison)} ${this.tr('try_later')} ${this.tr('team_informed')}`
      } else if (data.state === 'blocked' && data.blocked_reason === 'service_unavailable') {
        return `${this.tr('unavailable')} ${this.tr('team_informed')}`
      } else if (data.state === 'pending' && data.last_outcome === 'service_unavailable') {
        return this.tr('unavailable')
      } else if (data.state === 'pending' && data.last_outcome === 'not_passport') {
        return this.tr('not_passport')
      } else if (data.state === 'pending' && data.attempts > 0) {
        return this.retakeNotice(data.comparison)
      }

      return ''
    },
    retakeNotice (comparison) {
      const fields = (comparison || [])
        .filter((row) => row.status === 'unreadable')
        .map((row) => this.tr(`field_${row.field}`))

      return fields.length ? this.tr('retake_fields', { fields: fields.join(', ') }) : this.tr('retake')
    },
    preloadOcr () {
      if (this.ocrModule) return

      this.ocrModule = import(/* webpackChunkName: "passport-ocr-loader" */ './ccn_passport_ocr').then((module) => {
        module.loadOcrWorker().catch(() => {})

        return module
      }).catch(() => null)
    },
    releaseOcr () {
      this.ocrModule?.then((module) => module?.releaseOcrWorker())
      this.ocrModule = null
    },
    // Dates read as 2035-03-30 are shown as 30/03/2035.
    formatValue (value) {
      const match = String(value ?? '').match(/^(\d{4})-(\d{2})-(\d{2})$/)

      return match ? `${match[3]}/${match[2]}/${match[1]}` : value
    },
    renderQr () {
      import('qr-creator').then(({ default: Qr }) => {
        if (this.$refs.qrCanvas) {
          const url = new URL(document.location.href)

          url.searchParams.set(SCAN_PARAM, '1')
          Qr.render({ text: url.toString(), radius: 0.0, ecLevel: 'M', background: null, size: 132 },
            this.$refs.qrCanvas)
        }
      })
    },
    async openViewfinder () {
      this.scannerNotice = ''
      this.openingViewfinder = true

      try {
        const { default: viewfinder } = await import(/* webpackChunkName: "passport-viewfinder" */ './ccn_passport_viewfinder.vue')

        if (!this.isSending) this.viewfinder = markRaw(viewfinder)
      } catch {
        this.onScannerFallback('scanner_unavailable')
      } finally {
        this.openingViewfinder = false
      }
    },
    onScannerFallback (reason) {
      this.viewfinder = null
      this.scannerNotice = this.tr(reason)
    },
    onCaptured (blob) {
      this.viewfinder = null
      this.uploadFiles([new File([blob], 'passport-scan.jpg', { type: 'image/jpeg' })])
    },
    onFiles (event) {
      const files = Array.from(event.target.files || []).slice(0, 3)

      event.target.value = ''

      this.uploadFiles(files)
    },
    async uploadFiles (files) {
      if (!files.length || this.isSending) return

      const formData = new FormData()

      formData.append('submitter_slug', this.submitterSlug)
      formData.append('field_uuid', this.field.uuid)
      formData.append('locale', this.lang)
      files.forEach((file) => formData.append('files[]', file))

      this.isSending = true
      this.notice = ''
      this.scannerNotice = ''

      try {
        const resp = await fetch(this.url('/attachments'), { method: 'POST', body: formData, ...this.fetchOptions })
        const data = await resp.json().catch(() => ({}))

        if (resp.status === 202) {
          this.state = 'reading'
          clearTimeout(this.pollTimer)
          this.pollTimer = setTimeout(this.refresh, 2000)
        } else {
          this.notice = data.error || this.tr('error')
        }
      } catch (e) {
        this.notice = this.tr('error')
      } finally {
        this.isSending = false
      }
    },
    async decide (decision) {
      if (decision === 'refuse' && !window.confirm(this.tr('confirm_refuse'))) return

      this.isSending = true

      try {
        const resp = await fetch(this.url('/decision'), {
          method: 'POST',
          ...this.fetchOptions,
          headers: { 'Content-Type': 'application/json', ...this.fetchOptions.headers },
          body: JSON.stringify({
            submitter_slug: this.submitterSlug,
            field_uuid: this.field.uuid,
            proposal_id: this.payload.proposal_id,
            decision,
            locale: this.lang
          })
        })

        if (resp.ok && decision === 'accept') {
          // The read-only values and the document preview must show the passport values (research R12).
          window.location.reload()
        } else {
          await this.refresh()
        }
      } finally {
        this.isSending = false
      }
    },
    submit () {
      if (SETTLED.includes(this.state)) return Promise.resolve({})

      return Promise.reject(new Error('Passport not verified'))
    }
  }
}
</script>
