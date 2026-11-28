# frozen_string_literal: true

# CCN fork — 004 passport verification (research W9): the passport upload's size is refused before Rails parses the
# multipart body (the controller only sees parameters after parsing). 411 without Content-Length, 413 above 25 MB.
class CcnPassportUploadLimit
  PATH = '/api/ccn/passport_verification/attachments'
  MAX_BYTES = 25 * 1024 * 1024

  def initialize(app)
    @app = app
  end

  def call(env)
    return @app.call(env) unless env['PATH_INFO'] == PATH && env['REQUEST_METHOD'] == 'POST'

    length = env['CONTENT_LENGTH']

    return refuse(411, 'Content-Length required') if length.blank?
    return refuse(413, 'File too large') if length.to_i > MAX_BYTES

    @app.call(env)
  end

  private

  def refuse(status, message)
    [status, { 'content-type' => 'application/json' }, [{ error: message, code: 'file_too_large' }.to_json]]
  end
end

Rails.application.config.middleware.insert_before ApiPathConsiderJsonMiddleware, CcnPassportUploadLimit
