# frozen_string_literal: true

# CCN fork — 004 passport verification: the field-level configuration and the template-level rules
# (specs/004-passport-verification, data-model §1, research V4, V8, V12).
describe Ccn::PassportConfig do
  let(:account) { create(:account) }
  let(:author) { create(:user, account:) }
  let(:template) { create_passport_template(account:, author:) }
  let(:fields) { template.fields }
  let(:passport_field) { fields.find { |f| f['type'] == 'verification' } }

  def validate(fields: template.fields, submitters: template.submitters)
    described_class.validate_template!(fields:, submitters:, account:)
  end

  def with_field(name, changes)
    template.fields.map { |f| f['name'] == name ? f.merge(changes) : f }
  end

  it 'builds the runtime configuration with resolved field uuids' do
    config = described_class.build(passport_field, fields)

    expect(config.field_uuid).to eq(passport_field['uuid'])
    expect(config.mapped_uuid('surname')).to eq(passport_field_uuid(template, 'SURNAME'))
    expect(config.file_field_uuid).to eq(passport_field_uuid(template, 'Passport photo'))
    expect(config.min_expiry).to eq(Date.new(2028, 2, 10))
    expect(config.max_attempts).to eq(10)
    expect(config.test).to be(true)
  end

  it 'defaults to two failed readings and honors an explicit threshold' do
    field = passport_field.deep_dup
    options = field.dig('preferences', 'ccn_passport')
    options.delete('fail_threshold')

    expect(described_class.build(field, fields).fail_threshold).to eq(2)

    options['fail_threshold'] = 4
    expect(described_class.build(field, fields).fail_threshold).to eq(4)
  end

  it 'accepts a valid template and ignores templates without a passport field' do
    expect { validate }.not_to raise_error
    expect { validate(fields: fields.reject { |f| f['type'] == 'verification' }) }.not_to raise_error
  end

  it 'refuses an unknown mapped field, an editable identity field, a formula and conditions' do
    options = ccn_passport_options('fields' => CcnPassportHelpers::PASSPORT_FIELD_NAMES.merge('surname' => 'Nope'))

    expect do
      validate(fields: with_field('Passport check',
                                  'preferences' => { 'ccn_method' => 'passport', 'ccn_passport' => options }))
    end
      .to raise_error(described_class::Invalid, /no field named 'Nope'/)
    expect { validate(fields: with_field('SURNAME', 'readonly' => false)) }
      .to raise_error(described_class::Invalid, /must be read-only/)
    expect { validate(fields: with_field('SURNAME', 'preferences' => { 'formula' => '{{x}}' })) }
      .to raise_error(described_class::Invalid, /formula/)
    expect { validate(fields: with_field('SURNAME', 'conditions' => [{ 'field_uuid' => 'x', 'action' => 'equal' }])) }
      .to raise_error(described_class::Invalid, /conditions/)
  end

  it 'refuses a non-date birth date field, a non-file passport field and bad dates or integers' do
    expect { validate(fields: with_field('Date of birth', 'type' => 'text')) }
      .to raise_error(described_class::Invalid, /date field/)
    expect { validate(fields: with_field('Passport photo', 'type' => 'text')) }
      .to raise_error(described_class::Invalid, /file field/)

    %w[min_expiry max_birth_date].each do |key|
      options = ccn_passport_options(key => '31/12/2008')
      bad = with_field('Passport check', 'preferences' => { 'ccn_method' => 'passport', 'ccn_passport' => options })

      expect { validate(fields: bad) }.to raise_error(described_class::Invalid, /#{key}/)
    end

    bad = with_field('Passport check', 'preferences' => { 'ccn_method' => 'passport',
                                                          'ccn_passport' => ccn_passport_options('max_attempts' => 0) })
    expect { validate(fields: bad) }.to raise_error(described_class::Invalid, /max_attempts/)
  end

  it 'requires the verification field read-only and required, one per signer, one signer, no delegation' do
    expect { validate(fields: with_field('Passport check', 'readonly' => false)) }
      .to raise_error(described_class::Invalid, /read-only and required/)
    expect { validate(fields: fields + [passport_field.merge('uuid' => SecureRandom.uuid)]) }
      .to raise_error(described_class::Invalid, /one passport verification field/)
    expect { validate(submitters: template.submitters + [{ 'uuid' => SecureRandom.uuid, 'name' => 'Second' }]) }
      .to raise_error(described_class::Invalid, /single-submitter/)

    create(:account_config, account:, key: AccountConfig::ALLOW_TO_DELEGATE_KEY, value: true)

    expect { validate }.to raise_error(described_class::Invalid, /delegation/)
  end
end
