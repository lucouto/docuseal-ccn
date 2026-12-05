# frozen_string_literal: true

# CCN fork — 004 passport verification inside the signing form (specs/004-passport-verification): the signer
# endpoints, the completion gate (upstream's own "ID Not Verified"), corrections from the server's reading, the
# blocking paths, staff validation, the pin, the webhook payload. The reading service and the comparison are
# stubbed here; they have their own specs.
describe 'CCN passport verification' do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account:) }
  let(:template) { create_passport_template(account:, author: admin) }
  let(:identity) do
    { 'surname' => 'SPECIMEN', 'first_names' => 'Marie', 'birth_date' => '2004-05-17',
      'passport_number' => '12AB34567', 'expiry' => '2031-09-01', 'nationality' => 'French' }
  end
  let(:submitter) { create_passport_submission(template, identity) }
  let(:field_uuid) { passport_field_uuid(template, 'Passport check') }
  let(:reading) do
    { 'surname' => 'SPECIMEN', 'first_names' => 'Marie Claire', 'birth_date' => '2004-05-17',
      'passport_number' => '12AB34568', 'expiry' => '2031-09-01', 'nationality' => 'FRA' }
  end

  before do
    allow(Sidekiq).to receive(:redis).and_yield(FakeReminderRedis.new)
    allow(Ccn::PassportReader).to receive(:call).and_return({ 'status' => 'succeeded' })
  end

  def json
    response.parsed_body
  end

  def photo
    Rack::Test::UploadedFile.new(Rails.root.join('spec/fixtures/sample-image.png'), 'image/png')
  end

  def upload(files = [photo], slug: submitter.slug, uuid: field_uuid)
    post '/api/ccn/passport_verification/attachments',
         params: { submitter_slug: slug, field_uuid: uuid, files: }
  end

  def record
    CcnPassportVerification.find_by!(submitter_id: submitter.id)
  end

  # The signing page posts decisions as JSON (ApiPathConsiderJsonMiddleware reads every /api body as JSON).
  def decide(decision, proposal_id: record.proposal_id, **extra)
    post '/api/ccn/passport_verification/decision',
         headers: { 'Content-Type' => 'application/json' },
         params: { submitter_slug: submitter.slug, field_uuid:, proposal_id:, decision: }.merge(extra).to_json
  end

  def comparison_result(verdict, proposed: {}, unreadable: [])
    if %i[unreadable not_passport].include?(verdict) && unreadable.empty?
      return Ccn::PassportComparison::Result.new(verdict:, comparison: [], proposed: {})
    end

    rows = %w[surname first_names birth_date passport_number expiry].map do |key|
      status = if unreadable.include?(key)
                 'unreadable'
               else
                 proposed.key?(key) ? 'differs' : 'match'
               end
      { 'field' => key, 'form_value' => identity[key], 'passport_value' => status == 'unreadable' ? nil : reading[key],
        'status' => status }
    end

    Ccn::PassportComparison::Result.new(verdict:, comparison: rows, proposed:, reading: reading.except(*unreadable),
                                        doubtful_fields: unreadable)
  end

  # Uploads, then runs the reading job synchronously with the comparison stubbed to `verdict`.
  def read_with(verdict, proposed: {}, unreadable: [], files: [photo])
    upload(files)
    expect(response).to have_http_status(:accepted)

    result = comparison_result(verdict, proposed:, unreadable:)
    allow(Ccn::PassportComparison).to receive(:call).and_return(result)
    CcnPassportReadJob.new.perform(record.id, json['attempt_id'])
    record.update!(last_upload_at: 1.minute.ago) # the 20-second spacing between uploads
  end

  def fail_service
    upload
    expect(response).to have_http_status(:accepted)

    allow(Ccn::PassportReader).to receive(:call).and_raise(Ccn::PassportReader::ServiceUnavailable)
    CcnPassportReadJob.new.perform(record.id, json['attempt_id'])
    record.update!(last_upload_at: 1.minute.ago)
  end

  def complete_verification
    submitter.submission_events.find_by!(event_type: 'complete_verification').data
  end

  def signature_uuid
    Submitters.create_attachment!(submitter, photo).uuid
  end

  def complete!(extra = {})
    sig = passport_field_uuid(template, 'Signature')

    put "/s/#{submitter.slug}", params: { completed: 'true', values: { sig => signature_uuid }.merge(extra) }
  end

  describe 'upload' do
    it 'starts a reading and enqueues the job and its queue deadline' do
      expect { upload }.to change(CcnPassportReadJob.jobs, :size).by(1)
                                                                 .and change(CcnPassportDeadlineJob.jobs, :size).by(1)

      expect(response).to have_http_status(:accepted)
      expect(record).to have_attributes(state: 'reading', attempts: 1, uploads_total: 1)
      expect(submitter.attachments.count).to eq(1)
    end

    it 'refuses an unknown field, a missing file, an upload too soon and a delegating account' do
      upload(uuid: SecureRandom.uuid)
      expect(json['code']).to eq('invalid_field')

      upload([])
      expect(json['code']).to eq('no_file')

      read_with(:unreadable)
      record.update!(last_upload_at: Time.current)
      upload
      expect(json['code']).to eq('too_soon')

      record.update!(last_upload_at: 1.minute.ago)
      create(:account_config, account:, key: AccountConfig::ALLOW_TO_DELEGATE_KEY, value: true)
      upload
      expect(json['code']).to eq('delegation_enabled')
      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'answers 404 for an unknown slug and refuses oversized or length-less bodies before parsing' do
      upload(slug: 'nope')
      expect(response).to have_http_status(:not_found)

      limit = CcnPassportUploadLimit.new(->(_env) { [200, {}, ['ok']] })
      env = { 'PATH_INFO' => CcnPassportUploadLimit::PATH, 'REQUEST_METHOD' => 'POST' }

      expect(limit.call(env).first).to eq(411)
      expect(limit.call(env.merge('CONTENT_LENGTH' => (26 * 1024 * 1024).to_s)).first).to eq(413)
      expect(limit.call(env.merge('CONTENT_LENGTH' => '1000')).first).to eq(200)
    end
  end

  describe 'the completion gate (upstream merge_default_values, unchanged)' do
    it 'refuses completion before verification and refuses a posted verification value' do
      complete!
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('ID Not Verified')

      complete!(field_uuid => 'Verified')
      expect(response).to have_http_status(:unprocessable_content)
      expect(submitter.reload.completed_at).to be_nil
    end

    it 'lets a verified signer complete; the audit trail records the verification' do
      read_with(:match)

      expect(record.state).to eq('verified')
      expect(complete_verification).to include('outcome' => 'verified', 'doubtful_fields' => [])
      expect(submitter.reload.values[passport_field_uuid(template, 'Passport photo')])
        .to eq(record.data['settled_attachment_uuids'])

      complete!
      expect(response).to have_http_status(:ok)
      expect(submitter.reload.completed_at).to be_present
    end

    it 'lets a match with doubts complete and pins only matching fields and the passport files' do
      first_names_uuid = passport_field_uuid(template, 'First names')
      surname_uuid = passport_field_uuid(template, 'SURNAME')
      nationality_uuid = passport_field_uuid(template, 'Nationality')
      file_uuid = passport_field_uuid(template, 'Passport photo')
      submitter.update!(values: { first_names_uuid => 'Marie Églantine' })

      read_with(:match_with_doubts, unreadable: %w[first_names])

      expect(record).to have_attributes(state: 'verified', outcome: 'match_with_doubts')
      files = record.data['settled_attachment_uuids']
      expect(record.data['pinned']).to include(surname_uuid => 'SPECIMEN', file_uuid => files)
      expect(record.data['pinned'].keys).not_to include(first_names_uuid, nationality_uuid)
      expect(submitter.reload.values[first_names_uuid]).to eq('Marie Églantine')
      expect(complete_verification).to include('method' => 'passport', 'outcome' => 'match_with_doubts',
                                               'doubtful_fields' => ['first_names'])

      complete!
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'corrections' do
    let(:proposed) { { 'first_names' => 'Marie Claire', 'passport_number' => '12AB34568' } }

    it 'writes the passport values from the server reading on accept, ignoring values in the request' do
      read_with(:differs, proposed:)
      expect(record.state).to eq('corrections_proposed')

      get '/api/ccn/passport_verification', params: { submitter_slug: submitter.slug, field_uuid: }
      expect(json['comparison'].pluck('status')).to include('differs')

      decide('accept', proposal_id: 'stale')
      expect(json['code']).to eq('not_allowed')

      decide('accept', values: { passport_field_uuid(template, 'Passport number') => 'FORGED' })

      expect(response).to have_http_status(:ok)
      expect(record.state).to eq('corrected')
      expect(submitter.reload.values[passport_field_uuid(template, 'Passport number')]).to eq('12AB34568')
      expect(submitter.values[passport_field_uuid(template, 'First names')]).to eq('Marie Claire')
      expect(record.outcomes.pluck('outcome')).to include('corrected')
    end

    it 'keeps the corrected values when a stale copy of the signer is saved afterwards (pin)' do
      read_with(:differs, proposed:)
      stale = Submitter.find(submitter.id)

      decide('accept')

      stale.values = stale.values.merge(passport_field_uuid(template, 'Passport number') => '12AB34567')
      stale.save!

      expect(submitter.reload.values[passport_field_uuid(template, 'Passport number')]).to eq('12AB34568')
    end

    it 'blocks on refuse and records one blocked outcome' do
      read_with(:differs, proposed:)

      decide('refuse')

      expect(record).to have_attributes(state: 'blocked', blocked_reason: 'refused')
      expect(record.outcomes.count { |o| o['blocked_reason'] == 'refused' }).to eq(1)

      upload
      expect(json['code']).to eq('not_allowed')
    end
  end

  describe 'retry and blocking paths' do
    it 'lets the signer complete after two unreadable passport readings and keeps the attached passport files' do
      read_with(:unreadable, unreadable: %w[surname first_names])
      expect(record).to have_attributes(state: 'pending', failed_readings: 1)

      read_with(:unreadable, unreadable: %w[surname first_names], files: [photo, photo])
      expect(record).to have_attributes(state: 'verified', blocked_reason: nil, failed_readings: 2,
                                        current_attempt_id: nil, revision: 4)
      expect(record.outcomes.pluck('outcome')).to eq(['unverified_pass'])
      files = record.data['settled_attachment_uuids']
      file_uuid = passport_field_uuid(template, 'Passport photo')
      expect(files).to match_array(record.data['attempts_log'].last.fetch('attachment_uuids'))
      expect(files.size).to eq(2)
      expect(submitter.reload.values[file_uuid]).to eq(files)
      # R4: the matching fields and the passport files are pinned; the doubtful ones are not.
      expect(record.data['pinned']).to include(file_uuid => files)
      expect(record.data['pinned'].keys)
        .not_to include(passport_field_uuid(template, 'SURNAME'), passport_field_uuid(template, 'First names'))
      expect(record.data['pinned'].keys).to include(passport_field_uuid(template, 'Passport number'))
      expect(complete_verification).to include('method' => 'lenient', 'outcome' => 'unverified_pass',
                                               'doubtful_fields' => %w[surname first_names])

      complete!
      expect(response).to have_http_status(:ok)
    end

    it 'blocks when no passport is ever recognised (another document, or nothing read)' do
      read_with(:not_passport)
      expect(record).to have_attributes(state: 'pending', failed_readings: 1)

      read_with(:unreadable)

      expect(record).to have_attributes(state: 'blocked', blocked_reason: 'unreadable', failed_readings: 2)
      expect(submitter.submission_events.where(event_type: 'complete_verification')).to be_empty
    end

    it 'keeps the best unreadable reading and its files when a later retry is worse' do
      read_with(:unreadable, unreadable: %w[surname])
      best_files = record.data['settled_attachment_uuids']
      read_with(:not_passport)

      expect(record.data['settled_attachment_uuids']).to eq(best_files)
      expect(record.data['pinned'].keys).not_to include(passport_field_uuid(template, 'SURNAME'))
      expect(record.data['pinned']).to include(passport_field_uuid(template, 'First names') => 'Marie')
      expect(record.outcomes.last['payload'])
        .to include('outcome' => 'unverified_pass', 'doubtful_fields' => ['surname'], 'attachment_uuids' => best_files)
      expect(record.data['comparison']).to include(a_hash_including('field' => 'surname', 'status' => 'unreadable'))
      expect(record.data['attempts_log'].last['superseded_at']).to be_present
    end

    it 'returns unreadable field keys and statuses for the retry notice' do
      read_with(:unreadable, unreadable: %w[surname expiry])

      get '/api/ccn/passport_verification', params: { submitter_slug: submitter.slug, field_uuid: }

      expect(json).to include('state' => 'pending', 'last_outcome' => 'unreadable')
      expect(json['comparison'].select { |row| row['status'] == 'unreadable' }.pluck('field')).to eq(%w[surname expiry])
    end

    it 'blocks after two service failures when no passport was ever recognised' do
      fail_service
      expect(record).to have_attributes(state: 'pending', attempts: 0, service_failures: 1)

      fail_service

      expect(record).to have_attributes(state: 'blocked', blocked_reason: 'service_unavailable', attempts: 0,
                                        service_failures: 2)
      expect(submitter.submission_events.where(event_type: 'complete_verification')).to be_empty
    end

    it 'passes after two service failures when an earlier reading recognised the passport' do
      read_with(:unreadable, unreadable: %w[first_names surname])
      fail_service
      fail_service

      expect(record).to have_attributes(state: 'verified', blocked_reason: nil, outcome: 'unverified_pass')
      expect(complete_verification).to include('method' => 'lenient', 'outcome' => 'unverified_pass',
                                               'doubtful_fields' => %w[surname first_names])
    end

    it 'blocks for good on an expired passport' do
      read_with(:expired)

      expect(record).to have_attributes(state: 'blocked', blocked_reason: 'expired')

      upload
      expect(json['code']).to eq('not_allowed')
    end

    it 'settles an attempt that ran past its deadline as a service failure' do
      upload
      attempt_id = json['attempt_id']

      travel 6.minutes do
        CcnPassportDeadlineJob.new.perform(record.id, attempt_id)
      end

      expect(record).to have_attributes(state: 'pending', service_failures: 1, current_attempt_id: nil)
    end
  end

  describe 'staff validation' do
    let(:headers) { { 'x-auth-token': admin.access_token.token, 'Content-Type': 'application/json' } }

    def validate_as_staff(body = {}, token_headers: headers)
      post "/api/ccn/submitters/#{submitter.id}/passport_verification",
           headers: token_headers, params: { status: 'staff_validated', validated_by: 'Support' }.merge(body).to_json
    end

    it 'validates for an admin token, records the actor, and lets the signer complete without upload' do
      validate_as_staff

      expect(response).to have_http_status(:ok)
      expect(record).to have_attributes(state: 'staff_validated', validated_by_user_id: admin.id,
                                        validated_by_name: 'Support')

      complete!
      expect(response).to have_http_status(:ok)

      get "/api/ccn/submitters/#{submitter.id}/passport_verification", headers: headers
      expect(json).to include('outcome' => 'staff_validated', 'validated_by_name' => 'Support', 'doubtful_fields' => [])
    end

    it 'reports match with doubts and the doubtful fields on staff GET' do
      read_with(:match_with_doubts, unreadable: %w[first_names])

      get "/api/ccn/submitters/#{submitter.id}/passport_verification", headers: headers

      expect(json).to include('state' => 'verified', 'outcome' => 'match_with_doubts',
                              'doubtful_fields' => ['first_names'])
      expect(json['pinned'].keys).not_to include('first_names', 'nationality')
    end

    it 'reports unverified pass with every unreadable field on staff GET' do
      2.times { read_with(:unreadable, unreadable: Ccn::PassportConfig::COMPARED_KEYS) }

      get "/api/ccn/submitters/#{submitter.id}/passport_verification", headers: headers

      expect(json).to include('state' => 'verified', 'outcome' => 'unverified_pass',
                              'doubtful_fields' => Ccn::PassportConfig::COMPARED_KEYS)
    end

    it 'refuses an editor token and a policy block, on the signer or on the origin form' do
      editor = create(:user, account:, role: User::EDITOR_ROLE)
      validate_as_staff({}, token_headers: headers.merge('x-auth-token': editor.access_token.token))
      expect(response).to have_http_status(:forbidden)

      read_with(:other_person)
      validate_as_staff
      expect(json['code']).to eq('final_policy_block')

      replacement = create_passport_submission(template, identity)
      body = { status: 'staff_validated', origin_submitter_id: submitter.id }.to_json
      post "/api/ccn/submitters/#{replacement.id}/passport_verification", headers:, params: body
      expect(json['code']).to eq('final_policy_block')
    end
  end

  describe 'webhook delivery' do
    it 'delivers the stored match with doubts outcome, field names and file URLs to the owning account' do
      webhook = create(:webhook_url, account:, url: 'https://n8n.example.com/passport',
                                     events: ['ccn.passport_verification'])
      create(:webhook_url, account: create(:account), url: 'https://other.example.com/x',
                           events: ['ccn.passport_verification'])
      stub_request(:post, 'https://n8n.example.com/passport').to_return(status: 200)

      read_with(:match_with_doubts, unreadable: %w[first_names])
      entry = record.outcomes.last

      CcnSendPassportWebhookJob.new.perform('record_id' => record.id, 'event_id' => entry['event_id'])
      job = CcnSendPassportWebhookJob.jobs.find { |j| j['args'].first['webhook_url_id'] == webhook.id }
      CcnSendPassportWebhookJob.new.perform(job['args'].first)

      delivered = a_request(:post, 'https://n8n.example.com/passport').with do |req|
        body = JSON.parse(req.body)
        body['event_type'] == 'ccn.passport_verification' && body.dig('data', 'event_id') == entry['event_id'] &&
          body.dig('data', 'outcome') == 'match_with_doubts' &&
          body.dig('data', 'doubtful_fields') == ['first_names'] &&
          body.dig('data', 'passport_files', 0, 'url').present? &&
          body['data']['submitter'].exclude?('slug')
      end
      expect(delivered).to have_been_requested.once
      expect(CcnSendPassportWebhookJob.jobs.count { |j| j['args'].first['webhook_url_id'] }).to eq(1)
      expect(record.reload.outcomes.last['deliveries'][webhook.id.to_s]).to be_present
    end
  end

  describe 'limits, retention, payload and old forms' do
    it 'blocks for good when the last allowed attempt settles without success (attempt cap)' do
      template.update!(fields: template.fields.map do |f|
        f['type'] == 'verification' ? f.deep_merge('preferences' => { 'ccn_passport' => { 'max_attempts' => 2 } }) : f
      end)

      2.times { read_with(:unreadable) }

      expect(record).to have_attributes(state: 'blocked', blocked_reason: 'attempts_exhausted')
      expect(record.outcomes.pluck('outcome')).to eq(['blocked'])
      expect(submitter.submission_events.exists?(event_type: 'complete_verification')).to be(false)
      upload
      expect(json['code']).to eq('not_allowed')
    end

    it 'purges the files of a superseded attempt after the retention window, keeping the settled ones' do
      read_with(:unreadable)
      read_with(:match)
      settled = record.data['settled_attachment_uuids']

      expect(submitter.attachments.count).to eq(2)

      travel CcnPassportPurgeJob::RETENTION + 1.day do
        CcnPassportPurgeJob.new.perform(record.id)
      end

      expect(submitter.attachments.reload.pluck(:uuid)).to eq(settled)
    end

    it 'stores a blocked payload with the signer message, the reading and the template test flag' do
      read_with(:expired)
      payload = record.outcomes.last['payload']

      expect(payload).to include('outcome' => 'blocked', 'blocked_reason' => 'expired',
                                 'submission_id' => submitter.submission_id)
      expect(payload['template']).to include('id' => template.id, 'test' => true)
      expect(payload['signer_message']['en']).to include('10/02/2028')
      expect(payload['signer_message']['fr']).to include('10/02/2028')
      expect(payload['reading']).to include('passport_number' => '12AB34568')
      expect(payload['reading']).not_to have_key('confidence')
      expect(payload['attachment_uuids']).to eq(record.data['settled_attachment_uuids'])
      expect(payload['submitter']).not_to have_key('slug')
    end

    it 'leaves a form whose snapshot predates the passport field on the upstream flow' do
      submitter.submission.update!(template_fields: template.fields.reject { |f| f['type'] == 'verification' })

      complete!

      expect(response).to have_http_status(:ok)
      expect(CcnPassportVerification.exists?(submitter_id: submitter.id)).to be(false)
    end
  end

  describe 'review A fixes' do
    let(:headers) { { 'x-auth-token': admin.access_token.token, 'Content-Type': 'application/json' } }

    def staff_post(signer, body)
      body = { status: 'staff_validated' }.merge(body).to_json
      post "/api/ccn/submitters/#{signer.id}/passport_verification", headers:, params: body
    end

    it 'answers a repeated staff validation with the stored state (idempotent)' do
      2.times { staff_post(submitter, origin_revision: 0) }

      expect(response).to have_http_status(:ok)
      expect(json['state']).to eq('staff_validated')
    end

    it 'requires an existing, blocked, unchanged origin for a replacement form' do
      read_with(:unreadable)
      record.update!(state: 'blocked', blocked_reason: 'unreadable') # a record created before 007
      replacement = create_passport_submission(template, identity)

      staff_post(replacement, origin_submitter_id: submitter.id)
      expect(json['code']).to eq('stale_origin')

      staff_post(replacement, origin_submitter_id: 0, origin_revision: 1)
      expect(json['code']).to eq('stale_origin')

      staff_post(replacement, origin_submitter_id: submitter.id, origin_revision: record.revision)
      expect(response).to have_http_status(:ok)
    end

    it 'refuses a template saved without the required flag on the verification field, whatever the route' do
      fields = template.fields.map { |f| f['type'] == 'verification' ? f.merge('required' => false) : f }

      expect(template.update(fields:)).to be(false)
      expect(template.errors[:fields].join).to include('read-only and required')
    end

    it 'refuses a PDF above the reading service byte limit at upload instead of counting a failed reading' do
      allow(ENV).to receive(:fetch).and_call_original
      allow(ENV).to receive(:fetch).with('CCN_PASSPORT_MAX_AZURE_BYTES', 4_194_304).and_return('1000')

      upload([Rack::Test::UploadedFile.new(Rails.root.join('spec/fixtures/sample-document.pdf'), 'application/pdf')])

      expect(json['code']).to eq('file_too_large')
      expect(record.attempts).to eq(0)
    end

    it 'marks a delivery to a removed webhook URL as dropped, so files can be purged' do
      webhook = create(:webhook_url, account:, url: 'https://n8n.example.com/p', events: ['ccn.passport_verification'])
      read_with(:match)
      entry = record.outcomes.last
      CcnSendPassportWebhookJob.new.perform('record_id' => record.id, 'event_id' => entry['event_id'])
      webhook.destroy!

      CcnSendPassportWebhookJob.new.perform('record_id' => record.id, 'event_id' => entry['event_id'],
                                            'webhook_url_id' => webhook.id, 'attempt' => 0)

      expect(record.reload.outcomes.last['deliveries'][webhook.id.to_s]).to eq('dropped')
    end
  end

  it 'deletes the verification row with the submission' do
    read_with(:match)
    id = record.id

    submitter.submission.destroy!

    expect(CcnPassportVerification.exists?(id)).to be(false)
  end
end
