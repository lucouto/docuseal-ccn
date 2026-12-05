# frozen_string_literal: true

describe Ccn::PassportComparison do
  subject(:result) { described_class.call(analyze_results: bodies, baseline:, config:) }

  let(:baseline) do
    { surname: 'Specimen Test', first_names: 'Echantillon, Marie Claire', birth_date: '15/06/2000',
      passport_number: 'zz 000-0001', expiry: '2030-02-08', nationality: 'GBR' }
  end
  let(:config) { { min_expiry: Date.new(2028, 2, 8), max_birth_date: Date.new(2008, 12, 31) } }
  let(:bodies) { [fixture(:match)] }

  def fixture(name)
    JSON.parse(Rails.root.join("spec/fixtures/ccn_passport/#{name}.json").read)
  end

  def fields(body)
    body.dig('analyzeResult', 'documents', 0, 'fields')
  end

  {
    'match' => :match, 'differs_number_given_names' => :differs, 'surname_incomplete' => :differs,
    'other_person' => :other_person, 'expired' => :expired, 'born_2009' => :too_young,
    'not_passport' => :not_passport, 'nothing' => :unreadable, 'low_confidence' => :match, 'running' => :unreadable,
    'conflict_a' => :differs, 'conflict_b' => :differs
  }.each do |name, verdict|
    context "with the #{name} specimen" do
      let(:bodies) { [fixture(name)] }

      it "returns #{verdict}" do
        expect(result.verdict).to eq(verdict)
        expect(result.proposed).to be_empty unless verdict == :differs
      end
    end
  end

  it 'formats the reading, accepts varied form spelling and displays nationality separately' do
    expect(result.reading).to include(
      surname: 'SPÉCIMEN TEST', first_names: 'Échantillon Marie Claire', birth_date: '2000-06-15',
      passport_number: 'ZZ0000001', expiry: '2030-02-08', nationality: 'FRA', doc_type: 'idDocument.passport'
    )
    expect(result.comparison.pluck(:field))
      .to contain_exactly('surname', 'first_names', 'birth_date', 'passport_number', 'expiry')
    expect(result.comparison.pluck(:status)).to all(eq('match'))
    expect(result.comparison.find { |row| row[:field] == 'birth_date' }).to include(form_value: '2000-06-15')
    expect(result.proposed).to be_empty
  end

  it 'proposes the clearly read number and complete given names' do
    bodies.replace([fixture(:differs_number_given_names)])

    expect(result.proposed).to eq('first_names' => 'Échantillon Louise Claire', 'passport_number' => 'ZZ0000002')
  end

  it 'sends a blank identity to staff review instead of treating it as another person or proposing it' do
    baseline.transform_values! { '' }

    expect(result.verdict).to eq(:needs_review)
    expect(result.proposed).to be_empty
  end

  it 'sends a different surname with a blank birth date to staff review (no identity anchor)' do
    baseline[:surname] = 'Autre Nom'
    baseline[:birth_date] = ''

    expect(result.verdict).to eq(:needs_review)
  end

  it 'proposes the clearly read value when the form field is blank' do
    baseline[:passport_number] = ''
    baseline[:expiry] = ''

    expect(result.verdict).to eq(:differs)
    expect(result.proposed).to eq('passport_number' => 'ZZ0000001', 'expiry' => '2030-02-08')
  end

  it 'proposes the complete surname when the form omits part of it' do
    bodies.replace([fixture(:surname_incomplete)])

    expect(result.proposed).to eq('surname' => 'SPÉCIMEN TEST EXEMPLE')
  end

  it 'proposes all given names when the form omits one' do
    baseline[:first_names] = 'Echantillon Marie'

    expect(result.proposed).to eq('first_names' => 'Échantillon Marie Claire')
  end

  it 'treats MRZ agreement below the floor as clear and retains visual accents' do
    bodies.replace([fixture(:low_confidence)])
    baseline[:first_names] = 'Echantillon'

    expect(result.verdict).to eq(:differs)
    expect(result.reading[:confidence][:first_names]).to eq(0.481)
    expect(result.reading[:clear][:first_names]).to be(true)
    expect(result.proposed).to eq('first_names' => 'Échantillon Marie Claire')
  end

  it 'prefers the MRZ when the two zones disagree' do
    fields(bodies.first)['DocumentNumber']['valueString'] = 'ZZ0000999'

    expect(result.verdict).to eq(:match)
    expect(result.reading[:passport_number]).to eq('ZZ0000001')
  end

  it 'accepts a matching reading at the readable floor' do
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first)['DocumentNumber']['confidence'] = 0.5

    expect(result.verdict).to eq(:match)
    expect(result.reading[:clear][:passport_number]).to be(false)
  end

  it 'passes with doubts when only the given names are unreadable' do
    bodies.replace([fixture(:first_names_unreadable)])

    expect(result.verdict).to eq(:match_with_doubts)
    expect(result.doubtful_fields).to eq(['first_names'])
    expect(result.reading[:confidence][:first_names]).to eq(0.426)
    expect(result.comparison.pluck(:status)).to contain_exactly('match', 'match', 'match', 'match', 'unreadable')
    expect(result.proposed).to be_empty
  end

  it 'keeps the reading unreadable when the surname is unreadable' do
    fields(bodies.first)['LastName']['confidence'] = 0.426
    fields(bodies.first).dig('MachineReadableZone', 'valueObject').delete('LastName')

    expect(result.verdict).to eq(:unreadable)
    expect(result.comparison).to include(a_hash_including(field: 'surname', status: 'unreadable'))
  end

  it 'asks for a retry, without proposing changes, when an anchored difference comes with an unreadable field' do
    bodies.replace([fixture(:differs_number_given_names)])
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first)['MiddleName']['confidence'] = 0.8499

    expect(result.verdict).to eq(:unreadable)
    expect(result.reading[:confidence][:first_names]).to eq(0.85)
    expect(result.reading[:clear][:first_names]).to be(false)
    expect(result.comparison).to include(a_hash_including(field: 'first_names', status: 'unreadable'))
    expect(result.proposed).to be_empty
  end

  it 'passes with doubts for an unreadable expiry without applying the expiry policy' do
    bodies.replace([fixture(:expired)])
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first)['DateOfExpiration']['confidence'] = 0.499

    expect(result.verdict).to eq(:match_with_doubts)
    expect(result.doubtful_fields).to eq(['expiry'])
    expect(result.reading[:expiry]).to be_nil
  end

  it 'applies expiry before age, identity and unreadable fields' do
    bodies.replace([fixture(:other_person)])
    passport_fields = fields(bodies.first)
    passport_fields.delete('MachineReadableZone')
    passport_fields.delete('FirstName')
    passport_fields['DateOfBirth']['valueDate'] = '2009-01-01'
    passport_fields['DateOfExpiration']['valueDate'] = '2028-02-07'

    expect(result.verdict).to eq(:expired)
    expect(result.proposed).to be_empty
  end

  it 'applies age before identity and unreadable fields' do
    bodies.replace([fixture('born_2009')])
    baseline[:surname] = 'Another Specimen'
    fields(bodies.first).delete('FirstName')
    fields(bodies.first).dig('MachineReadableZone', 'valueObject').delete('FirstName')

    expect(result.verdict).to eq(:too_young)
    expect(result.proposed).to be_empty
  end

  it 'applies the identity block when surname and birth date clearly differ despite unreadable fields' do
    bodies.replace([fixture(:other_person)])
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first).delete('DocumentNumber')

    expect(result.verdict).to eq(:other_person)
    expect(result.proposed).to be_empty
  end

  it 'does not apply the identity block when the birth date difference is unclear' do
    bodies.replace([fixture(:other_person)])
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first)['DateOfBirth']['confidence'] = 0.7

    expect(result.verdict).to eq(:needs_review)
    expect(result.proposed).to be_empty
  end

  it 'accepts expiry and birth dates on their policy boundaries' do
    config[:min_expiry] = Date.new(2030, 2, 8)
    config[:max_birth_date] = Date.new(2000, 6, 15)

    expect(result.verdict).to eq(:match)
  end

  it 'prefers the most readable passport over an earlier incomplete passport and a driver licence' do
    incomplete = fixture(:match)
    fields(incomplete).delete('MachineReadableZone')
    fields(incomplete).delete('FirstName')
    bodies.unshift(fixture(:not_passport), incomplete)

    expect(result.verdict).to eq(:match)
  end

  it 'rejects differing passport numbers before evaluating the best reading' do
    bodies.replace([fixture(:not_passport), fixture(:conflict_a), fixture(:conflict_b)])

    expect(result.verdict).to eq(:unreadable)
    expect(result.reason).to eq('conflicting_documents')
    expect(result.reading).to be_nil
    expect(result.proposed).to be_empty
  end

  it 'accepts multiple files with the same normalised passport number' do
    other = fixture(:match)
    fields(other).delete('MachineReadableZone')
    fields(other)['DocumentNumber']['valueString'] = 'zz-000 0001'
    bodies << other

    expect(result.verdict).to eq(:match)
  end

  %w[2000-06-15T00:00:00 2000-6-15 2000-02-30 5/06/2000 2000/06/15].each do |invalid_date|
    it "treats the invalid form date #{invalid_date} as missing and proposes the clearly read date" do
      baseline[:birth_date] = invalid_date

      expect(result.verdict).to eq(:differs)
      expect(result.comparison).to include(a_hash_including(field: 'birth_date', form_value: nil, status: 'differs'))
      expect(result.proposed).to eq('birth_date' => '2000-06-15')
    end
  end

  it 'rejects invalid passport dates even at high confidence' do
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first)['DateOfBirth']['valueDate'] = '2000-02-30'

    expect(result.verdict).to eq(:unreadable)
    expect(result.reading[:birth_date]).to be_nil
  end

  it 'bounds passport, form and proposed strings to 200 characters' do
    fields(bodies.first).delete('MachineReadableZone')
    fields(bodies.first)['LastName']['valueString'] = 'É' * 201
    baseline[:surname] = 'X' * 201

    expect(result.reading[:surname]).to eq('É' * 200)
    expect(result.proposed).to eq('surname' => 'É' * 200)
    expect(result.comparison).to include(a_hash_including(field: 'surname', form_value: 'X' * 200))
  end
end
