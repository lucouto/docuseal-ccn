# frozen_string_literal: true

# CCN fork — 004 passport verification: a WYD-like template (read-only identity fields pre-filled by the API, a
# read-only passport file field, a required read-only passport verification field) and Azure fixtures.
module CcnPassportHelpers
  PASSPORT_FIELD_NAMES = {
    'surname' => 'SURNAME', 'first_names' => 'First names', 'birth_date' => 'Date of birth',
    'passport_number' => 'Passport number', 'expiry' => 'Passport valid until', 'nationality' => 'Nationality',
    'passport_file' => 'Passport photo'
  }.freeze

  def ccn_passport_options(overrides = {})
    { 'fields' => PASSPORT_FIELD_NAMES, 'min_expiry' => '2028-02-10', 'max_birth_date' => '2008-12-31',
      'fail_threshold' => 3, 'max_attempts' => 10, 'test' => true }.merge(overrides)
  end

  def ccn_passport_fields(submitter_uuid, attachment_uuid, options: ccn_passport_options)
    area = lambda do |y|
      [{ 'x' => 0.1, 'y' => y, 'w' => 0.3, 'h' => 0.03, 'attachment_uuid' => attachment_uuid, 'page' => 0 }]
    end
    text = lambda do |name, y, type = 'text'|
      { 'uuid' => SecureRandom.uuid, 'submitter_uuid' => submitter_uuid, 'name' => name, 'type' => type,
        'readonly' => true, 'required' => false, 'preferences' => {}, 'areas' => area.call(y) }
    end

    [
      text.call('SURNAME', 0.05), text.call('First names', 0.1), text.call('Date of birth', 0.15, 'date'),
      text.call('Passport number', 0.2), text.call('Passport valid until', 0.25, 'date'),
      text.call('Nationality', 0.3), text.call('Passport photo', 0.35, 'file'),
      { 'uuid' => SecureRandom.uuid, 'submitter_uuid' => submitter_uuid, 'name' => 'Passport check',
        'type' => 'verification', 'readonly' => true, 'required' => true, 'areas' => area.call(0.4),
        'preferences' => { 'ccn_method' => 'passport', 'ccn_passport' => options } },
      { 'uuid' => SecureRandom.uuid, 'submitter_uuid' => submitter_uuid, 'name' => 'Signature', 'type' => 'signature',
        'required' => true, 'preferences' => {}, 'areas' => area.call(0.6) }
    ]
  end

  def create_passport_template(account:, author:, options: ccn_passport_options)
    template = create(:template, account:, author:, only_field_types: %w[text])
    submitter_uuid = template.submitters.first['uuid']
    attachment_uuid = template.schema.first['attachment_uuid']

    template.update!(fields: ccn_passport_fields(submitter_uuid, attachment_uuid, options:))
    template
  end

  # A submission as WF1 creates it: identity values pre-filled through the API (they become the snapshot's
  # default values), the participant invited.
  def create_passport_submission(template, identity)
    names = PASSPORT_FIELD_NAMES
    fields = template.fields.map do |field|
      key = names.key(field['name'])

      key && identity.key?(key) ? field.merge('default_value' => identity[key]) : field
    end

    submission = create(:submission, template:, created_by_user: template.author)
    submission.update!(template_fields: fields)
    create(:submitter, submission:, uuid: template.submitters.first['uuid'], account_id: template.account_id)
  end

  def ccn_passport_fixture(name)
    JSON.parse(Rails.root.join("spec/fixtures/ccn_passport/#{name}.json").read)
  end

  def passport_field_uuid(template, name)
    template.fields.find { |f| f['name'] == name }['uuid']
  end
end

RSpec.configure { |config| config.include CcnPassportHelpers }
