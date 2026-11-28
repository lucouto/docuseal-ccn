# frozen_string_literal: true

describe Ccn::PassportReader do
  let(:endpoint) { 'https://passport-azure.test' }
  let(:key) { 'specimen-test-key' }
  let(:analyze_url) do
    "#{endpoint}/documentintelligence/documentModels/prebuilt-idDocument:analyze?api-version=2024-11-30"
  end
  let(:operation_url) { "#{endpoint}/documentintelligence/documentModels/prebuilt-idDocument/analyzeResults/specimen" }
  let(:match_body) { fixture(:match) }
  let(:pdf_bytes) { '%PDF specimen'.b }
  let(:deadline) { Time.current + 45 }
  let(:headers) { { 'Ocp-Apim-Subscription-Key' => key } }

  before do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('CCN_AZURE_DI_ENDPOINT').and_return(endpoint)
    allow(ENV).to receive(:fetch).with('CCN_AZURE_DI_KEY').and_return(key)
    allow(ENV).to receive(:fetch).with('CCN_PASSPORT_MAX_AZURE_BYTES', 4_194_304).and_return(4_194_304)
    allow(described_class).to receive(:sleep_for)
  end

  def fixture(name)
    Rails.root.join("spec/fixtures/ccn_passport/#{name}.json").read
  end

  it 'posts the PDF and returns the succeeded body after one running poll' do
    post = stub_request(:post, analyze_url)
           .with(body: pdf_bytes, headers: headers.merge('Content-Type' => 'application/pdf'))
           .to_return(status: 202, headers: { 'Operation-Location' => operation_url })
    poll = stub_request(:get, operation_url).with(headers:).to_return(
      { status: 200, body: fixture(:running) }, { status: 200, body: match_body }
    )

    expect(described_class.call(pdf_bytes, content_type: 'application/pdf')).to eq(JSON.parse(match_body))
    expect(post).to have_been_requested.once
    expect(poll).to have_been_requested.twice
    expect(described_class).to have_received(:sleep_for).with(1.5).twice
  end

  it 'sanitises a 401 from the analyze request' do
    stub_request(:post, analyze_url).to_return(status: 401, body: 'private response')

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
      .to raise_error(described_class::ServiceUnavailable, 'HTTP 401')
  end

  it 'sanitises a 500 from a poll' do
    stub_request(:post, analyze_url).to_return(status: 202, headers: { 'Operation-Location' => operation_url })
    stub_request(:get, operation_url).to_return(status: 500, body: 'private response')

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
      .to raise_error(described_class::ServiceUnavailable, 'HTTP 500')
  end

  it 'fails when Azure reports a failed analysis' do
    stub_request(:post, analyze_url).to_return(status: 202, headers: { 'Operation-Location' => operation_url })
    stub_request(:get, operation_url)
      .to_return(status: 200, body: '{"status":"failed","error":{"message":"private response"}}')

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
      .to raise_error(described_class::ServiceUnavailable, described_class::ServiceUnavailable.name)
  end

  it 'fails when Azure omits the operation location' do
    stub_request(:post, analyze_url).to_return(status: 202)

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
      .to raise_error(described_class::ServiceUnavailable)
  end

  it 'keeps the subscription key on the configured origin' do
    stub_request(:post, analyze_url)
      .to_return(status: 202, headers: { 'Operation-Location' => 'https://different-origin.test/result' })

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
      .to raise_error(described_class::ServiceUnavailable)
  end

  it 'sanitises transport timeouts' do
    stub_request(:post, analyze_url).to_raise(Net::ReadTimeout.new('private response'))

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
      .to raise_error(described_class::ServiceUnavailable, 'Faraday::TimeoutError') { |error| expect(error.cause).to be_nil }
  end

  %w[CCN_AZURE_DI_ENDPOINT CCN_AZURE_DI_KEY].each do |variable|
    it "fails before upload when #{variable} is missing" do
      allow(ENV).to receive(:fetch).with(variable).and_raise(KeyError)

      expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline:) }
        .to raise_error(described_class::ServiceUnavailable, 'KeyError')
    end
  end

  it 'fails before upload when the deadline has passed' do
    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline: Time.current - 1) }
      .to raise_error(described_class::ServiceUnavailable)
  end

  it 'stops polling when the deadline expires' do
    now = Time.current
    allow(Time).to receive(:current).and_return(now)
    allow(described_class).to receive(:sleep_for).with(1.5) { allow(Time).to receive(:current).and_return(now + 45) }
    post = stub_request(:post, analyze_url).to_return(status: 202, headers: { 'Operation-Location' => operation_url })

    expect { described_class.call(pdf_bytes, content_type: 'application/pdf', deadline: now + 45) }
      .to raise_error(described_class::ServiceUnavailable)
    expect(post).to have_been_requested.once
  end

  context 'with oversized uploads' do
    let(:png_bytes) { Vips::Image.black(3000, 1200).pngsave_buffer(compression: 0) }

    before do
      allow(ENV).to receive(:fetch).with('CCN_PASSPORT_MAX_AZURE_BYTES', 4_194_304).and_return('100000')
    end

    it 'downscales a PNG and uploads it as JPEG within the byte limit' do
      post = stub_request(:post, analyze_url).with(headers: headers.merge('Content-Type' => 'image/jpeg')) do |request|
        request.body.start_with?("\xFF\xD8".b) && request.body.bytesize <= 100_000 &&
          Vips::Image.new_from_buffer(request.body, '').width == 2400
      end.to_return(status: 202, headers: { 'Operation-Location' => operation_url })
      stub_request(:get, operation_url).to_return(status: 200, body: match_body)

      expect(described_class.call(png_bytes, content_type: 'image/png', deadline:)).to eq(JSON.parse(match_body))
      expect(post).to have_been_requested.once
    end

    it 'refuses the resized JPEG if it still exceeds the limit' do
      allow(ENV).to receive(:fetch).with('CCN_PASSPORT_MAX_AZURE_BYTES', 4_194_304).and_return('100')

      expect { described_class.call(png_bytes, content_type: 'image/png', deadline:) }
        .to raise_error(described_class::FileTooLarge)
    end

    %w[image/heic image/heif application/pdf].each do |content_type|
      it "refuses oversized #{content_type} before upload" do
        expect { described_class.call('x'.b * 100_001, content_type:, deadline:) }
          .to raise_error(described_class::FileTooLarge)
      end
    end
  end

  it 'refuses an image over 40 megapixels before upload' do
    bytes = 'specimen image bytes'.b
    image = instance_double(Vips::Image, width: 8001, height: 5000)
    allow(ImageUtils).to receive(:load_vips).with(bytes, content_type: 'image/jpeg').and_return(image)

    expect { described_class.call(bytes, content_type: 'image/jpeg', deadline:) }
      .to raise_error(described_class::FileTooLarge)
  end

  it 'sends a HEIC photo as it is, without decoding it' do
    allow(ImageUtils).to receive(:load_vips)
    post = stub_request(:post, analyze_url).with(headers: headers.merge('Content-Type' => 'image/heic'))
                                           .to_return(status: 202, headers: { 'Operation-Location' => operation_url })
    stub_request(:get, operation_url).to_return(status: 200, body: match_body)

    expect(described_class.call('heic bytes'.b, content_type: 'image/heic', deadline:)).to eq(JSON.parse(match_body))
    expect(post).to have_been_requested.once
    expect(ImageUtils).not_to have_received(:load_vips)
  end

  it 'reports an image it cannot decode as InvalidImage, not as a service failure' do
    allow(ImageUtils).to receive(:load_vips).and_raise(Vips::Error)

    expect { described_class.call('broken'.b, content_type: 'image/jpeg', deadline:) }
      .to raise_error(described_class::InvalidImage)
  end
end
