# frozen_string_literal: true

module Api
  # CCN fork — the signing page's passport step (specs/004-passport-verification, contracts/signer-api.md).
  # Authorised by the submitter slug like upstream's Api::AttachmentsController, plus Submitters::AuthorizedForForm.
  # The request body never carries values: corrections are written from the server's own reading (FR-016).
  class CcnPassportVerificationsController < ActionController::API
    include ActionController::Cookies
    include ActiveStorage::SetCurrent

    MAX_FILES = 3
    MAX_FILE_BYTES = 15.megabytes
    MAX_PIXELS = 40_000_000
    MAX_PDF_PAGES = 10
    MIN_UPLOAD_INTERVAL = 20.seconds
    ACCEPTED_TYPES = %w[image/jpeg image/png image/heic image/heif application/pdf].freeze
    UNSHRINKABLE_TYPES = %w[image/heic image/heif application/pdf].freeze

    Refused = Class.new(StandardError) do
      attr_reader :code

      def initialize(code)
        @code = code
        super
      end
    end

    around_action :with_signer_locale
    before_action :load_passport_step

    rescue_from Refused do |e|
      render json: { error: I18n.t("ccn_passport_#{e.code}"), code: e.code }, status: :unprocessable_content
    end

    rescue_from ActiveRecord::RecordNotFound do
      render json: { error: I18n.t('not_found') }, status: :not_found
    end

    rescue_from Ccn::PassportVerification::Stale, Ccn::PassportVerification::NotAllowed do
      render json: { error: I18n.t('ccn_passport_not_allowed'), code: 'not_allowed' }, status: :unprocessable_content
    end

    def show
      render json: serialize
    end

    def attachments
      check_upload_allowed!

      files = Array.wrap(params[:files]).compact_blank

      raise Refused, 'no_file' if files.empty?
      raise Refused, 'invalid_file' if files.size > MAX_FILES

      files.each { |file| check_file!(file) }

      attachments = files.map { |file| Submitters.create_attachment!(@submitter, file) }
      attempt_id = start_attempt(attachments)

      render json: { state: 'reading', attempt_id: }, status: :accepted
    rescue Submitters::MaliciousFileExtension
      raise Refused, 'invalid_file'
    end

    def decision
      raise Refused, 'not_allowed' unless params[:decision].in?(%w[accept refuse])

      Ccn::PassportVerification.decide!(@record, @config, params[:proposal_id].to_s, params[:decision])

      render json: serialize(@record.reload)
    end

    private

    def with_signer_locale(&)
      I18n.with_locale(params[:locale].to_s.presence_in(%w[en fr]) || I18n.default_locale, &)
    end

    def load_passport_step
      @submitter = Submitter.find_by!(slug: params[:submitter_slug].to_s)

      raise Refused, 'form_completed' if @submitter.completed_at?
      raise Refused, 'not_allowed' unless can_use?(@submitter)

      @record, @config = Ccn::PassportVerification.load(@submitter)

      raise Refused, 'invalid_field' if @record.nil? || @config.field_uuid != params[:field_uuid].to_s
    rescue Ccn::PassportConfig::Invalid
      raise Refused, 'invalid_field'
    end

    def can_use?(submitter)
      !submitter.declined_at? &&
        !submitter.submission.archived_at? &&
        !submitter.submission.expired? &&
        !submitter.submission.template&.archived_at? &&
        Submitters::AuthorizedForForm.call(submitter, nil, request)
    end

    # The order of contracts/signer-api.md; nothing is stored before every check passed.
    def check_upload_allowed!
      raise Refused, 'reading_in_progress' if @record.state == 'reading'
      raise Refused, 'not_allowed' if @record.settled? || @record.final_block? ||
                                      @record.state == 'corrections_proposed'
      raise Refused, 'attempts_exhausted' if @record.attempts >= @config.max_attempts ||
                                             @record.uploads_total >= Ccn::PassportVerification.max_uploads
      raise Refused, 'too_soon' if @record.last_upload_at && @record.last_upload_at > MIN_UPLOAD_INTERVAL.ago
      raise Refused, 'delegation_enabled' if Ccn::PassportConfig.delegation_allowed?(@submitter.account)
    end

    def check_file!(file)
      raise Refused, 'invalid_file' unless file.respond_to?(:tempfile)
      raise Refused, 'file_too_large' if file.size > MAX_FILE_BYTES

      content_type = Marcel::MimeType.for(file.tempfile, name: file.original_filename)

      raise Refused, 'invalid_file' unless ACCEPTED_TYPES.include?(content_type)
      # The reading service's byte limit: photos are shrunk to fit, HEIC and PDF cannot be (review A, item 5).
      raise Refused, 'file_too_large' if UNSHRINKABLE_TYPES.include?(content_type) && file.size > azure_byte_limit

      content_type == 'application/pdf' ? check_pdf!(file) : check_pixels!(file, content_type)
    ensure
      file.tempfile.rewind if file.respond_to?(:tempfile)
    end

    def azure_byte_limit
      Integer(ENV.fetch('CCN_PASSPORT_MAX_AZURE_BYTES', 4_194_304))
    end

    def check_pdf!(file)
      pages = HexaPDF::Document.new(io: file.tempfile).pages.count

      raise Refused, 'file_too_large' if pages > MAX_PDF_PAGES
    rescue HexaPDF::Error
      raise Refused, 'invalid_file'
    end

    # HEIC may not be decodable here; the reading service then judges it (Azure accepts HEIF).
    def check_pixels!(file, content_type)
      return if content_type.in?(%w[image/heic image/heif])

      image = Vips::Image.new_from_file(file.tempfile.path, access: :sequential)

      raise Refused, 'file_too_large' if image.width * image.height > MAX_PIXELS
    rescue Vips::Error
      raise Refused, 'invalid_file'
    end

    def start_attempt(attachments)
      attempt_id = Ccn::PassportVerification.start_attempt!(@record, @config, attachments.map(&:uuid))

      CcnPassportReadJob.perform_async(@record.id, attempt_id)
      CcnPassportDeadlineJob.perform_in(CcnPassportDeadlineJob::QUEUE_DEADLINE + 5.seconds, @record.id, attempt_id)

      attempt_id
    rescue Ccn::PassportVerification::Stale, Ccn::PassportVerification::NotAllowed
      attachments.each(&:purge_later)

      raise
    end

    def serialize(record = @record)
      data = record.data

      {
        state: record.state,
        outcome: record.outcome,
        doubtful_fields: record.doubtful_fields,
        attempts: record.attempts,
        max_attempts: @config.max_attempts,
        blocked_reason: record.blocked_reason,
        proposal_id: record.proposal_id,
        comparison: record.state == 'reading' ? nil : labelled_comparison(data['comparison']),
        nationality: data.dig('reading', 'nationality'),
        last_outcome: Array.wrap(data['attempts_log']).filter_map { |a| a['outcome'] }.last,
        message: message(record)
      }.reject { |key, value| value.nil? && key != :blocked_reason }
    end

    def labelled_comparison(rows)
      return if rows.blank?

      submission = @submitter.submission
      fields = (submission.template_fields || submission.template.fields).index_by { |f| f['uuid'] }

      rows.map do |row|
        field = fields[@config.mapped_uuid(row['field'])].to_h

        row.merge('label' => field['title'].presence || field['name'])
      end
    end

    def message(record)
      key = record.outcome == 'unverified_pass' ? record.outcome : record.state
      key = "blocked_#{record.blocked_reason}" if record.blocked_reason

      I18n.t("ccn_passport_msg_#{key}", date: @config.min_expiry.strftime('%d/%m/%Y'), default: '')
    end
  end
end
