# frozen_string_literal: true

module Ccn
  # Passport verification configuration (specs/004-passport-verification, data-model §1, research V12): it lives in
  # the verification field's own `preferences` — `{ "ccn_method": "passport", "ccn_passport": { … } }` — so it is
  # snapshotted with `submission.template_fields` and a form keeps the rules it was sent with.
  module PassportConfig
    Invalid = Class.new(StandardError)

    METHOD = 'passport'
    MAPPED_KEYS = %w[surname first_names birth_date passport_number expiry nationality].freeze
    COMPARED_KEYS = %w[surname first_names birth_date passport_number expiry].freeze
    DATE_KEYS = %w[birth_date expiry].freeze
    FILE_KEY = 'passport_file'
    DEFAULTS = { 'fail_threshold' => 2, 'max_attempts' => 10 }.freeze

    Config = Struct.new(:field_uuid, :submitter_uuid, :field_uuids, :file_field_uuid, :min_expiry, :max_birth_date,
                        :fail_threshold, :max_attempts, :test) do
      def mapped_uuid(key)
        field_uuids[key.to_s]
      end
    end

    module_function

    def passport_field?(field)
      field.is_a?(Hash) && field['type'] == 'verification' && field.dig('preferences', 'ccn_method') == METHOD
    end

    # The submitter's passport verification field in a field list (the submission's snapshot or the template's).
    def field_for_submitter(fields, submitter_uuid)
      Array.wrap(fields).find { |f| passport_field?(f) && f['submitter_uuid'] == submitter_uuid }
    end

    # Builds the runtime configuration of one passport field; raises Invalid with a readable detail.
    def build(field, fields)
      raise Invalid, 'not a passport verification field' unless passport_field?(field)

      options = field.dig('preferences', 'ccn_passport')

      raise Invalid, 'preferences.ccn_passport must be an object' unless options.is_a?(Hash)

      mapping = options['fields']

      raise Invalid, 'preferences.ccn_passport.fields must be an object' unless mapping.is_a?(Hash)

      submitter_uuid = field['submitter_uuid']
      field_uuids = MAPPED_KEYS.index_with { |key| mapped_field(fields, mapping, key, submitter_uuid)['uuid'] }
      file_field = mapped_field(fields, mapping, FILE_KEY, submitter_uuid)

      raise Invalid, "#{FILE_KEY} must be a file field" unless file_field['type'] == 'file'

      Config.new(field_uuid: field['uuid'], submitter_uuid:, field_uuids:, file_field_uuid: file_field['uuid'],
                 min_expiry: date_option(options, 'min_expiry'), max_birth_date: date_option(options, 'max_birth_date'),
                 fail_threshold: integer_option(options, 'fail_threshold'),
                 max_attempts: integer_option(options, 'max_attempts'), test: options['test'] == true)
    end

    # Template-level rules (data-model §1, research V4, V8): exactly one passport field per signer, the field itself
    # read-only and required, a single-submitter template, and an account that does not allow delegation.
    def validate_template!(fields:, submitters:, account:)
      fields = Array.wrap(fields).map do |f|
        f.respond_to?(:to_unsafe_h) ? f.to_unsafe_h : f.to_h
      end.map(&:deep_stringify_keys)
      passport_fields = fields.select { |f| passport_field?(f) }

      return if passport_fields.empty?

      raise Invalid, 'only single-submitter templates are supported' if Array.wrap(submitters).size != 1
      raise Invalid, 'one passport verification field per submitter' if passport_fields.size != 1
      raise Invalid, 'not available while the account allows delegation' if delegation_allowed?(account)

      field = passport_fields.first

      raise Invalid, 'the verification field must be read-only and required' unless field['readonly'] == true &&
                                                                                    field['required'] == true

      build(field, fields)
    end

    def delegation_allowed?(account)
      return false unless account

      account.account_configs.exists?(key: AccountConfig::ALLOW_TO_DELEGATE_KEY, value: true)
    end

    def mapped_field(fields, mapping, key, submitter_uuid)
      name = mapping[key].to_s

      raise Invalid, "fields.#{key} is missing" if name.blank?

      field = Array.wrap(fields).find { |f| f['name'] == name && f['submitter_uuid'] == submitter_uuid }

      raise Invalid, "fields.#{key}: no field named '#{name}' for this submitter" unless field
      raise Invalid, "fields.#{key}: '#{name}' must be read-only" unless field['readonly'] == true
      raise Invalid, "fields.#{key}: '#{name}' must not have a formula" if field.dig('preferences', 'formula').present?
      raise Invalid, "fields.#{key}: '#{name}' must not have conditions" if field['conditions'].present?
      if DATE_KEYS.include?(key) && field['type'] != 'date'
        raise Invalid,
              "fields.#{key}: '#{name}' must be a date field"
      end

      field
    end

    def date_option(options, key)
      Date.iso8601(options[key].to_s)
    rescue Date::Error
      raise Invalid, "#{key} must be a date YYYY-MM-DD"
    end

    def integer_option(options, key)
      value = options.fetch(key, DEFAULTS[key])

      raise Invalid, "#{key} must be an integer from 1 to 50" unless value.is_a?(Integer) && value.between?(1, 50)

      value
    end
  end
end
