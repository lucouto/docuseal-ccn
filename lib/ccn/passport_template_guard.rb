# frozen_string_literal: true

module Ccn
  # Keeps a passport verification field valid whichever way a template is saved (review A, item 3): the API hook
  # (Ccn::TemplatePreferences::ApiHook) answers a translated 422 first, this validation also covers the web builder
  # (TemplatesController#update), where unticking "required" on the verification field would otherwise switch off
  # upstream's completion gate. Included in Template with one line (CCN-CHANGES.md).
  module PassportTemplateGuard
    extend ActiveSupport::Concern

    included do
      validate :ccn_passport_field_valid, if: -> { fields_changed? || submitters_changed? }
    end

    private

    def ccn_passport_field_valid
      Ccn::PassportConfig.validate_template!(fields:, submitters:, account:)
    rescue Ccn::PassportConfig::Invalid => e
      errors.add(:fields, I18n.t('ccn_passport_config_invalid', detail: e.message))
    end
  end
end
