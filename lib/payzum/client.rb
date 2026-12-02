# frozen_string_literal: true

require 'uri'
require 'securerandom'

module Payzum
  # HTTP client for the Payzum API: auth, retries, backoff, typed errors.
  #
  # Retry policy, and why it is narrower than it looks like it could be:
  #
  # Only three of the sixteen error codes are retryable. QUOTA_EXCEEDED arrives
  # as a 429 and is NOT one of them — it means too many invoices are open, so
  # retrying makes the situation worse. Treating every 429 as retryable is the
  # obvious mistake.
  #
  # More importantly, an unsafe request is never retried automatically: invoice
  # creation accepts an Idempotency-Key, but the API documents that as
  # best-effort with roughly 60 seconds of eventual consistency, and it does not
  # enforce order_id uniqueness. A blind retry can create a second real invoice
  # and charge twice.
  class Client
    CONSISTENCY_WINDOW = 60
    MAX_BACKOFF = 60

    attr_reader :config

    def initialize(config, transport: nil, sleeper: nil)
      @config = config
      @transport = transport || HTTPTransport.new
      @sleeper = sleeper || ->(seconds) { sleep(seconds) }
    end

    # Seconds to wait before the first safe retry of a create call.
    def self.consistency_window
      CONSISTENCY_WINDOW
    end

    # Perform a request and return the decoded body.
    def request(method:, path:, query: {}, json: nil, extra_headers: {},
                authenticated: true, retryable: true, exact_fields: [], min_retry_delay: 0)
      headers = build_headers(extra_headers, authenticated, !json.nil?)

      body = json.nil? ? nil : Json.encode_with_exact_numbers(json, exact_fields)

      url = "#{config.base_url.chomp('/')}#{path}"
      url += "?#{URI.encode_www_form(query)}" unless query.empty?

      attempt = 0

      loop do
        begin
          response = @transport.call(method: method, url: url, headers: headers, body: body, timeout: config.timeout)
        rescue TransportError => e
          # No response came back, so the server's state is unknown.
          raise e if !retryable || attempt >= config.max_retries

          backoff(attempt += 1, nil, min_retry_delay)
          next
        end

        return decode_body(response) if response.status >= 200 && response.status < 300

        error = to_api_error(response)
        raise error if !retryable || !error.retryable? || attempt >= config.max_retries

        backoff(attempt += 1, error.retry_after_seconds, min_retry_delay)
      end
    end

    # Create an invoice.
    #
    # Retries are enabled only when the caller supplies an Idempotency-Key, and
    # even then the first backoff clears the consistency window rather than
    # firing immediately.
    def create_payment(payload, idempotency_key = nil)
      headers = {}

      if idempotency_key
        if idempotency_key.empty? || idempotency_key.length > 255
          raise ValidationError.new('idempotencyKey', 'must be 1-255 characters')
        end

        headers['Idempotency-Key'] = idempotency_key
      end

      request(method: 'POST', path: '/v1/payment', json: payload, extra_headers: headers,
              authenticated: true, retryable: !idempotency_key.nil?,
              exact_fields: ['price_amount'], min_retry_delay: CONSISTENCY_WINDOW)
    end

    private

    def build_headers(extra, authenticated, has_body)
      headers = {
        'Accept' => 'application/json',
        'User-Agent' => "payzum-ruby/#{VERSION}"
      }.merge(extra)

      headers['x-api-key'] = config.api_key if authenticated
      headers['Content-Type'] = 'application/json' if has_body

      headers
    end

    def decode_body(response)
      return {} if response.body.empty?

      Json.decode_lossless(response.body)
    end

    # Honour Retry-After when the server sends it; otherwise exponential backoff
    # with jitter, so a fleet of workers does not resynchronise into a thundering
    # herd after a shared outage. Either way the delay never dips below the
    # per-request floor (the consistency window, for creates) and never exceeds
    # MAX_BACKOFF.
    def backoff(attempt, retry_after, floor_seconds)
      base =
        if retry_after
          # Clamp before multiplying: an absurd Retry-After used to overflow.
          [retry_after, MAX_BACKOFF].min
        else
          [2**attempt, MAX_BACKOFF].min
        end

      base = floor_seconds if base < floor_seconds
      base = MAX_BACKOFF if base > MAX_BACKOFF

      @sleeper.call(base + (SecureRandom.random_number * 1.0))
    end

    # A proxy error page is not an API error, but it still has to surface as
    # something typed rather than crash the caller.
    def decode_error_body(response)
      Json.decode_lossless(response.body)
    rescue ValidationError
      text = response.body.strip
      text = 'non-JSON error response' if text.empty?
      APIError.new(status_code: response.status, code: 'UNKNOWN', message: text)
    end

    def to_api_error(response)
      decoded = decode_error_body(response)
      return decoded if decoded.is_a?(APIError)

      raw = decoded['code'].is_a?(String) && !decoded['code'].empty? ? decoded['code'] : 'UNKNOWN'

      APIError.new(
        status_code: response.status,
        code: raw,
        message: decoded['message'].to_s,
        legacy_slug: decoded['error'].is_a?(String) ? decoded['error'] : nil,
        retry_after_seconds: response.retry_after
      )
    end
  end
end
