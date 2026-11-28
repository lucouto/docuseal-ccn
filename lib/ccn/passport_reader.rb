# frozen_string_literal: true

require 'faraday'
require 'json'
require 'timeout'

module Ccn
  # Sends bounded passport uploads to Azure Document Intelligence and polls within the attempt deadline.
  module PassportReader
    class ServiceUnavailable < StandardError; end
    class FileTooLarge < StandardError; end
    # A file the server cannot decode as an image: treated as an unreadable photo, not as a service failure.
    class InvalidImage < StandardError; end

    ANALYZE_PATH = 'documentintelligence/documentModels/prebuilt-idDocument:analyze?api-version=2024-11-30'
    RESIZABLE_TYPES = %w[image/jpeg image/png].freeze
    MAX_PIXELS = 40_000_000
    MAX_EDGE = 2400
    HTTP_TIMEOUT = 10
    POLL_INTERVAL = 1.5

    module_function

    def call(bytes, content_type:, deadline: Time.current + 45)
      remaining_time(deadline)
      endpoint = ENV.fetch('CCN_AZURE_DI_ENDPOINT')
      key = ENV.fetch('CCN_AZURE_DI_KEY')
      raise ServiceUnavailable if endpoint.empty? || key.empty?

      client = Faraday.new(url: endpoint, headers: { 'Ocp-Apim-Subscription-Key' => key })
      bytes, content_type = prepare_upload(bytes, content_type)
      response = request(client, :post, ANALYZE_PATH, deadline) do |req|
        req.headers['Content-Type'] = content_type
        req.body = bytes
      end
      raise ServiceUnavailable, "HTTP #{response.status}" unless response.status == 202

      location = operation_location(response.headers['operation-location'], client.url_prefix)
      poll(client, location, deadline)
    rescue Faraday::Error, JSON::ParserError, KeyError, URI::InvalidURIError, ArgumentError => e
      raise ServiceUnavailable, e.class.name, cause: nil
    end

    def prepare_upload(bytes, content_type)
      limit = Integer(ENV.fetch('CCN_PASSPORT_MAX_AZURE_BYTES', 4_194_304))
      oversized = bytes.bytesize > limit
      raise FileTooLarge if oversized && RESIZABLE_TYPES.exclude?(content_type)
      # HEIC/HEIF go to Azure as they are (it reads HEIF; the image may lack libvips' HEIF loader) — Claude review.
      return [bytes, content_type] unless RESIZABLE_TYPES.include?(content_type)

      prepare_image(bytes, content_type, oversized, limit)
    end

    def prepare_image(bytes, content_type, oversized, limit)
      image = ImageUtils.load_vips(bytes, content_type:)
      raise FileTooLarge if image.width * image.height > MAX_PIXELS
      return [bytes, content_type] unless oversized

      thumbnail = image.thumbnail_image(MAX_EDGE, height: MAX_EDGE, size: :down)
      jpeg = thumbnail.write_to_buffer('.jpg', Q: 85, strip: true)
      raise FileTooLarge if jpeg.bytesize > limit

      [jpeg, 'image/jpeg']
    rescue Vips::Error => e
      raise InvalidImage, e.class.name, cause: nil
    end

    def operation_location(header, endpoint)
      raise ServiceUnavailable if header.to_s.empty?

      location = endpoint.merge(header)
      raise ServiceUnavailable unless location.origin == endpoint.origin && !location.userinfo

      location
    end

    def poll(client, location, deadline)
      loop do
        sleep_for([POLL_INTERVAL, remaining_time(deadline)].min)
        response = request(client, :get, location, deadline)
        result = JSON.parse(response.body)
        remaining_time(deadline)
        raise ServiceUnavailable unless result.is_a?(Hash)

        case result['status']
        when 'succeeded' then return result
        when 'running', 'notStarted' then next
        else raise ServiceUnavailable
        end
      end
    end

    def request(client, method, url, deadline)
      remaining = remaining_time(deadline)
      timeout = [HTTP_TIMEOUT, remaining].min

      response = Timeout.timeout(remaining, ServiceUnavailable, ServiceUnavailable.name) do
        client.run_request(method, url, nil, nil) do |req|
          req.options.open_timeout = timeout
          req.options.timeout = timeout
          yield req if block_given?
        end
      end
      remaining_time(deadline)
      raise ServiceUnavailable, "HTTP #{response.status}" unless (200...300).cover?(response.status)

      response
    end

    def remaining_time(deadline)
      remaining = deadline - Time.current
      raise ServiceUnavailable unless remaining.positive?

      remaining
    end

    def sleep_for(seconds)
      sleep(seconds)
    end
  end
end
