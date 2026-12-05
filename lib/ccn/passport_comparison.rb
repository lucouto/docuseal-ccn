# frozen_string_literal: true

require 'date'

module Ccn
  # Compares Azure's passport reading with the locked form values and proposes only clear corrections.
  module PassportComparison
    PASSPORT = 'idDocument.passport'
    COMPARED_FIELDS = %i[surname first_names birth_date passport_number expiry].freeze
    DATE_FIELDS = %i[birth_date expiry].freeze
    IDENTITY_FIELDS = %w[surname birth_date].freeze
    REQUIRED_MATCHES = (IDENTITY_FIELDS + %w[passport_number]).freeze
    AZURE_FIELDS = {
      surname: 'LastName', first_names: 'FirstName', birth_date: 'DateOfBirth',
      passport_number: 'DocumentNumber', expiry: 'DateOfExpiration', nationality: 'Nationality'
    }.freeze

    # The result interface requires keyword-only initialization.
    Result = Struct.new(:verdict, :comparison, :proposed, :reading, :reason, :doubtful_fields,
                        keyword_init: true) # rubocop:disable Style/RedundantStructKeywordInit

    Field = Struct.new(:value, :confidence, :clear) do
      def readable?
        value && (clear || confidence >= 0.5)
      end
    end

    module_function

    def call(analyze_results:, baseline:, config:)
      documents = analyze_results.map do |body|
        body['status'] == 'succeeded' ? Array(body.dig('analyzeResult', 'documents')) : []
      end
      return empty_result(:unreadable) if documents.all?(&:empty?)

      passports = documents.map do |file|
        file.select { |doc| doc['docType'] == PASSPORT }.map { |doc| [read_fields(doc), doc['confidence'].to_f] }
      end
      return empty_result(:not_passport) if passports.all?(&:empty?)
      return empty_result(:unreadable, 'conflicting_documents') if conflicting_numbers?(passports)

      fields, = passports.flatten(1).max_by do |values, confidence|
        compared = values.values_at(*COMPARED_FIELDS)
        [compared.count(&:readable?), compared.count(&:clear), confidence]
      end
      compare(fields, baseline, config)
    end

    def empty_result(verdict, reason = nil)
      Result.new(verdict:, comparison: [], proposed: {}, reason:, doubtful_fields: [])
    end

    def conflicting_numbers?(passports)
      numbers_by_file = passports.filter_map do |file|
        numbers = file.filter_map do |fields, _confidence|
          number = fields.fetch(:passport_number)
          number.value if number.readable?
        end
        numbers unless numbers.empty?
      end

      numbers_by_file.size > 1 && numbers_by_file.flatten.uniq.size > 1
    end

    def read_fields(document)
      visual = document['fields'] || {}
      mrz = visual['MachineReadableZone'] || {}

      AZURE_FIELDS.to_h do |field, name|
        reading = read_field(visual, mrz, name, field)
        reading = given_names(reading, read_field(visual, mrz, 'MiddleName', field)) if field == :first_names

        [field, reading]
      end
    end

    def read_field(visual, mrz, name, field)
      visual_field = visual[name] || {}
      mrz_field = mrz.dig('valueObject', name) || {}
      visual_value = raw_value(visual_field)
      mrz_value = raw_value(mrz_field)

      normalized_mrz = comparable(field, mrz_value)
      agree = normalized_mrz && normalized_mrz == comparable(field, visual_value)
      value = format_value(field, agree ? visual_value : (mrz_value || visual_value))
      confidence = visual_field['confidence'].to_f
      confidence = mrz_field.fetch('confidence') { [mrz['confidence'].to_f, confidence].max }.to_f if mrz_value

      Field.new(value, confidence, !value.nil? && (!!agree || confidence >= 0.85))
    end

    def raw_value(field)
      field.values_at('valueString', 'valueDate', 'valueCountryRegion', 'content').find do |value|
        value.is_a?(String) && !value.strip.empty?
      end
    end

    def given_names(first, middle)
      return first unless first.value && middle.value

      confidence = [first.confidence, middle.confidence].min
      Field.new("#{first.value} #{middle.value}", confidence, first.clear && middle.clear)
    end

    def compare(fields, baseline, config)
      rows = COMPARED_FIELDS.map { |field| comparison_row(field, fields.fetch(field), baseline[field]) }
      unreadable, differences = rows.partition { |row| row[:status] == 'unreadable' }
      differences = differences.select { |row| row[:status] == 'differs' }
      verdict = policy_verdict(fields, rows, config) || comparison_verdict(rows, unreadable, differences)

      Result.new(verdict:, comparison: rows, reading: reading(fields),
                 proposed: verdict == :differs ? differences.to_h { |row| row.values_at(:field, :passport_value) } : {},
                 doubtful_fields: verdict == :match_with_doubts ? unreadable.pluck(:field) : [])
    end

    def comparison_verdict(rows, unreadable, differences)
      # An unanchored discrepancy (surname and birth date both unconfirmed) goes to staff review. An anchored one with an
      # unreadable field asks for a retry rather than blocking (007, 2026-12-05: never trap a real person); after the
      # retry threshold the lenient pass reports the differing field as doubtful, so staff still check it.
      if differences.any?
        return :needs_review unless anchored?(rows)

        return unreadable.empty? ? :differs : :unreadable
      end
      return :match if unreadable.empty?

      REQUIRED_MATCHES.intersect?(unreadable.pluck(:field)) ? :unreadable : :match_with_doubts
    end

    def comparison_row(field, reading, form_value)
      form_value = form_value.to_s
      form_value = iso_date(form_value) if DATE_FIELDS.include?(field)
      # A blank (or unparsable) form value is a difference to correct when the passport is clear — Claude review.
      status = if !reading.readable?
                 'unreadable'
               elsif !form_value.to_s.empty? && comparable(field, form_value) == comparable(field, reading.value)
                 'match'
               else
                 reading.clear ? 'differs' : 'unreadable'
               end

      { field: field.to_s, form_value: form_value&.slice(0, 200),
        passport_value: reading.readable? ? reading.value[0, 200] : nil, status: }
    end

    # Corrections are only proposed when the surname or the birth date already matches the form (review C): otherwise a
    # blank or different identity could be replaced by another person's without anyone looking.
    def anchored?(rows)
      rows.any? { |row| IDENTITY_FIELDS.include?(row[:field]) && row[:status] == 'match' }
    end

    def policy_verdict(fields, rows, config)
      expiry = fields.fetch(:expiry)
      birth_date = fields.fetch(:birth_date)
      return :expired if expiry.clear && Date.iso8601(expiry.value, Date::GREGORIAN) < config.fetch(:min_expiry)
      if birth_date.clear && Date.iso8601(birth_date.value, Date::GREGORIAN) > config.fetch(:max_birth_date)
        return :too_young
      end

      # A blank form value is something to fill in, not evidence of another person (staging phone test, 2026-11-28).
      :other_person if rows.count do |row|
        IDENTITY_FIELDS.include?(row[:field]) && row[:status] == 'differs' && row[:form_value].present?
      end == 2
    end

    def reading(fields)
      return unless fields.values.any?(&:readable?)

      fields.transform_values { |field| field.value[0, 200] if field.readable? }.merge(
        doc_type: PASSPORT,
        confidence: fields.transform_values { |field| field.confidence.round(3) },
        clear: fields.transform_values(&:clear)
      )
    end

    def format_value(field, value)
      normalized = comparable(field, value)
      return if normalized.to_s.empty?

      case field
      when :surname then value.strip.upcase
      when :first_names
        value.tr(',', ' ').split.join(' ').downcase.gsub(/(?:\A|[\s\-'’])\p{L}/, &:upcase)
      when :birth_date, :expiry, :passport_number then normalized
      else value.strip
      end
    end

    def comparable(field, value)
      return unless value
      return iso_date(value) if DATE_FIELDS.include?(field)

      normalized = value.unicode_normalize(:nfd).gsub(/\p{M}/, '').upcase.gsub(/[^A-Z0-9]+/, ' ').strip
      field == :passport_number ? normalized.delete(' ') : normalized
    end

    def iso_date(value)
      iso = case value
            when /\A\d{4}-\d{2}-\d{2}\z/ then value
            when %r{\A\d{2}/\d{2}/\d{4}\z} then value.split('/').reverse.join('-')
            end
      Date.iso8601(iso, Date::GREGORIAN).iso8601 if iso
    rescue Date::Error
      nil
    end
  end
end
