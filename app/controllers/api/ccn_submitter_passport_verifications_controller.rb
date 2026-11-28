# frozen_string_literal: true

module Api
  # CCN fork — staff side of the passport step (specs/004-passport-verification, contracts/staff-api.md).
  # Only an account admin authenticated by an API token (not a session, not editor/viewer/integration/superadmin —
  # research V9, W17). Staff validation is bound to the original blocked signer and its revision (W4), so a
  # replacement form cannot launder an expired passport or another person's passport.
  class CcnSubmitterPassportVerificationsController < ApiBaseController
    include Ccn::AdminErrors

    before_action :require_admin_token!
    before_action { authorize!(:manage, current_account) }
    before_action :load_submitter

    def show
      record, config = Ccn::PassportVerification.load(@submitter, create: false) || [nil, nil]

      return render json: { outcome: 'none' } unless record

      render json: serialize(record, config)
    rescue Ccn::PassportConfig::Invalid
      render json: { outcome: 'none' }
    end

    def create
      return refuse('form_completed') if @submitter.completed_at?

      record, config = Ccn::PassportVerification.load(@submitter)

      return refuse('no_passport_step') unless record
      return refuse('final_policy_block') if params[:status] != 'staff_validated'

      check_origin!

      Ccn::PassportVerification.staff_validate!(record, config, user: @actor, name: params[:validated_by],
                                                                note: params[:note])

      render json: { state: 'staff_validated', validated_at: record.reload.validated_at }
    rescue Ccn::PassportConfig::Invalid
      refuse('no_passport_step')
    rescue Ccn::PassportVerification::NotAllowed
      refuse('final_policy_block')
    rescue Ccn::PassportVerification::Stale
      refuse('stale_origin')
    end

    private

    def require_admin_token!
      token = request.headers['X-Auth-Token'].to_s
      @actor = token.present? && User.joins(:access_token).active
                                     .find_by(access_token: { sha256: Digest::SHA256.hexdigest(token) })

      return if @actor && @actor.role == User::ADMIN_ROLE

      render json: { error: I18n.t('ccn_passport_forbidden') }, status: :forbidden
    end

    def load_submitter
      @submitter = Submitter.where(account_id: @actor.account_id).find(params[:submitter_id])
    end

    # The blocked form the decision was taken on (W4): not a policy block, and unchanged since.
    def check_origin!
      origin_id = params[:origin_submitter_id].presence || @submitter.id
      origin = Submitter.where(account_id: @actor.account_id).find_by(id: origin_id)
      origin_record = origin && CcnPassportVerification.find_by(submitter_id: origin.id)

      raise Ccn::PassportVerification::NotAllowed if origin_record&.policy_block?

      return unless params[:origin_revision].present? && origin_record

      raise Ccn::PassportVerification::Stale if origin_record.revision != params[:origin_revision].to_i
    end

    def refuse(code)
      render json: { error: I18n.t("ccn_passport_#{code}"), code: }, status: :unprocessable_content
    end

    def serialize(record, config)
      data = record.data

      {
        outcome: record.settled? ? record.state : 'none',
        state: record.state,
        revision: record.revision,
        blocked_reason: record.blocked_reason,
        attempts: record.attempts,
        max_attempts: config.max_attempts,
        reading: data['reading'],
        comparison: data['comparison'],
        pinned: pinned_identity(data['pinned'].to_h, config),
        validated_by_user_id: record.validated_by_user_id,
        validated_by_name: record.validated_by_name,
        validated_at: record.validated_at,
        history: Array.wrap(data['attempts_log']).map { |a| a.slice('id', 'started_at', 'outcome', 'superseded_at') }
      }
    end

    def pinned_identity(pinned, config)
      Ccn::PassportConfig::MAPPED_KEYS.index_with { |key| pinned[config.mapped_uuid(key)] }.compact
    end
  end
end
