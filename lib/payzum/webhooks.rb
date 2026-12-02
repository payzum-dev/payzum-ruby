# frozen_string_literal: true

require 'openssl'
require 'json'

module Payzum
  # Verification for the three webhook families Payzum sends.
  #
  # They are NOT interchangeable, and confusing them is the most expensive
  # mistake you can make with this API — 20 of the 21 Payzum cart plugins read
  # `x-payzum-signature` (the mass-payout header) for a payment IPN. The
  # signature never verifies, deliveries 401, the gateway retries five times and
  # dead-letters, and the order is silently never fulfilled.
  #
  #   payment IPN       HMAC-SHA-512  x-nowpayments-sig    key-sorted JSON
  #   CoinPayments IPN  HMAC-SHA-512  HMAC                 form-urlencoded
  #   mass payout       HMAC-SHA-256  X-Payzum-Signature   JSON, not sorted
  #
  # Header names are fixed and owned by this class. They are deliberately not
  # parameters: a setting is an invitation to fill it with the wrong value, which
  # is precisely how the plugins went wrong.
  class Verifier
    IPN_EVENT_TYPES = [
      'invoice.paid',
      'invoice.expired',
      'late_deposit_received',
      'wrong_token_received',
      'suspicious_token_received'
    ].freeze

    HEADER_PAYMENT_IPN  = 'x-nowpayments-sig'
    HEADER_MASS_PAYOUT  = 'x-payzum-signature'
    HEADER_COINPAYMENTS = 'hmac'
    HEADER_EVENT_ID     = 'x-payzum-event-id'

    DEFAULT_REPLAY_WINDOW = 600

    def initialize(secret, replay_window: DEFAULT_REPLAY_WINDOW)
      if secret.nil? || secret.empty?
        raise SignatureError.new(SignatureError::MALFORMED_PAYLOAD,
                                 'webhook secret is empty; it is shown once, at merchant creation or rotation')
      end

      unless replay_window.is_a?(Numeric) && replay_window.positive?
        raise SignatureError.new(SignatureError::MALFORMED_PAYLOAD,
                                 'replay window must be positive')
      end

      @secret = secret
      @replay_window = replay_window
    end

    # Verify a payment IPN and return its decoded payload.
    #
    # raw_body must be the bytes exactly as received, before any parsing.
    def verify_payment_ipn(raw_body, headers, now: nil)
      assert_signature(raw_body, headers, HEADER_PAYMENT_IPN, 'SHA512')

      payload = Json.decode_lossless(raw_body)
      assert_fresh(payload['event_at'], now)

      # The event id is signed inside the body; the header is only an
      # optimisation. If they disagree, this is not the delivery that was signed,
      # and deduplicating on the header would let a captured body be replayed
      # with a fresh id inside the replay window.
      header_id = event_id(headers)
      unless header_id.nil? || header_id == event_id_from_payload(payload)
        raise SignatureError.new(SignatureError::BAD_SIGNATURE,
                                 'x-payzum-event-id does not match the signed event_id')
      end

      payload
    end

    # Verify a mass-payout webhook and return its payload.
    def verify_mass_payout(raw_body, headers, now: nil)
      assert_signature(raw_body, headers, HEADER_MASS_PAYOUT, 'SHA256')

      payload = Json.decode_lossless(raw_body)
      assert_fresh(payload['eventAt'], now)

      header_id = event_id(headers)
      unless header_id.nil? || header_id == event_id_from_payload(payload)
        raise SignatureError.new(SignatureError::BAD_SIGNATURE,
                                 'x-payzum-event-id does not match the signed eventId')
      end

      payload
    end

    # Verify a CoinPayments-shaped IPN and return its form fields.
    #
    # No freshness check: the payload carries no timestamp, so a replay window is
    # impossible. Deduplicating on `ipn_id` is the only defence available.
    def verify_coinpayments_ipn(raw_body, headers)
      assert_signature(raw_body, headers, HEADER_COINPAYMENTS, 'SHA512')

      URI.decode_www_form(raw_body).to_h
    rescue ArgumentError
      raise SignatureError.new(SignatureError::MALFORMED_PAYLOAD, 'body is not form-urlencoded')
    end

    # The deduplication id from the header.
    #
    # Deprecated: the header is NOT covered by the signature. Deduplicate on
    # event_id_from_payload, which reads the signed value.
    def event_id(headers)
      header_value(headers, HEADER_EVENT_ID)
    end

    # The deduplication id carried INSIDE the signed body.
    def event_id_from_payload(payload)
      %w[event_id eventId ipn_id].each do |key|
        value = payload[key]
        return value if value.is_a?(String) && !value.empty?
      end

      nil
    end

    def self.event_type?(event)
      IPN_EVENT_TYPES.include?(event)
    end

    private

    def assert_signature(raw_body, headers, header_name, algorithm)
      provided = header_value(headers, header_name)

      if provided.nil? || provided.empty?
        raise SignatureError.new(
          SignatureError::MISSING_HEADER,
          "missing \"#{header_name}\" header. If you are seeing \"x-payzum-signature\" instead, " \
          'that is the mass-payout header and this is a different webhook family.'
        )
      end

      expected = OpenSSL::HMAC.hexdigest(algorithm, @secret, raw_body)
      given = provided.strip.downcase

      # Hex is case-insensitive. Compare lengths first so the constant-time
      # compare is only reached with equal-length strings.
      unless given.bytesize == expected.bytesize
        raise SignatureError.new(SignatureError::BAD_SIGNATURE, 'webhook signature has the wrong length')
      end

      return if OpenSSL.fixed_length_secure_compare(expected, given)

      raise SignatureError.new(
        SignatureError::BAD_SIGNATURE,
        'signature does not match. Verify against the RAW request bytes before parsing the JSON — ' \
        're-serialising reorders keys and breaks it.'
      )
    end

    def assert_fresh(raw_timestamp, now)
      unless raw_timestamp.is_a?(String) && !raw_timestamp.empty?
        raise SignatureError.new(SignatureError::MALFORMED_PAYLOAD,
                                 'signed payload carries no usable timestamp, so replay cannot be ruled out')
      end

      unless raw_timestamp.match?(/\A\d+\z/)
        raise SignatureError.new(SignatureError::MALFORMED_PAYLOAD, 'event timestamp is not a unix second')
      end

      seconds = raw_timestamp.to_i
      current = now || Time.now.to_i

      # Guard both directions: a far-future timestamp is clock skew or a forged
      # replay, and neither should be accepted.
      return if (current - seconds).abs <= @replay_window

      raise SignatureError.new(
        SignatureError::STALE_EVENT,
        "event timestamp #{seconds} is outside the #{@replay_window}s window around #{current}. " \
        'The signature is valid — this is a replay guard.'
      )
    end

    # Case-insensitive header lookup, and the CGI form (HTTP_X_NOWPAYMENTS_SIG).
    #
    # Frameworks normalise header casing differently — Rack upper-cases with
    # underscores, some proxies lower-case with dashes — and matching
    # case-sensitively would work in development and fail in production.
    def header_value(headers, name)
      want = name.downcase

      headers.each do |key, value|
        normalised = key.to_s.downcase.tr('_', '-')
        next unless normalised == want || normalised == "http-#{want}"

        return value.is_a?(Array) ? value.first : value.to_s
      end

      nil
    end
  end
end
