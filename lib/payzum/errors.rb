# frozen_string_literal: true

module Payzum
  # The sixteen codes the API emits.
  #
  # Branch on the code, never on the message: message text changes between
  # releases.
  module ErrorCode
    API_KEY_MISSING            = 'API_KEY_MISSING'
    API_KEY_MALFORMED          = 'API_KEY_MALFORMED'
    API_KEY_NOT_FOUND          = 'API_KEY_NOT_FOUND'
    MERCHANT_SUSPENDED         = 'MERCHANT_SUSPENDED'
    RATE_LIMIT_EXCEEDED        = 'RATE_LIMIT_EXCEEDED'
    INVALID_REQUEST            = 'INVALID_REQUEST'
    CURRENCY_NOT_SUPPORTED     = 'CURRENCY_NOT_SUPPORTED'
    RATE_PROVIDER_DOWN         = 'RATE_PROVIDER_DOWN'
    QUOTA_EXCEEDED             = 'QUOTA_EXCEEDED'
    PAYMENT_NOT_FOUND          = 'PAYMENT_NOT_FOUND'
    INTERNAL_ERROR             = 'INTERNAL_ERROR'
    AMOUNT_BELOW_MINIMUM       = 'AMOUNT_BELOW_MINIMUM'
    NO_ELIGIBLE_CURRENCIES     = 'NO_ELIGIBLE_CURRENCIES'
    RANGE_TOO_LARGE            = 'RANGE_TOO_LARGE'
    EXPORT_HISTORY_UNAVAILABLE = 'EXPORT_HISTORY_UNAVAILABLE'
    REPORT_NOT_FOUND           = 'REPORT_NOT_FOUND'

    ALL = [
      API_KEY_MISSING, API_KEY_MALFORMED, API_KEY_NOT_FOUND, MERCHANT_SUSPENDED,
      RATE_LIMIT_EXCEEDED, INVALID_REQUEST, CURRENCY_NOT_SUPPORTED, RATE_PROVIDER_DOWN,
      QUOTA_EXCEEDED, PAYMENT_NOT_FOUND, INTERNAL_ERROR, AMOUNT_BELOW_MINIMUM,
      NO_ELIGIBLE_CURRENCIES, RANGE_TOO_LARGE, EXPORT_HISTORY_UNAVAILABLE, REPORT_NOT_FOUND
    ].freeze

    # Only three are worth retrying.
    #
    # QUOTA_EXCEEDED is deliberately excluded even though it arrives as a 429: it
    # means too many invoices are open at once, so retrying makes it worse.
    RETRYABLE = [RATE_LIMIT_EXCEEDED, INTERNAL_ERROR, RATE_PROVIDER_DOWN].freeze

    def self.retryable?(code)
      RETRYABLE.include?(code)
    end

    def self.known?(code)
      ALL.include?(code)
    end
  end

  # Base class for everything this SDK raises.
  class Error < StandardError; end

  # Raised locally, before any network call, when the caller's input cannot work.
  class ValidationError < Error
    attr_reader :field

    def initialize(field, message)
      @field = field
      super(field ? "#{field}: #{message}" : message)
    end
  end

  # No HTTP response came back at all: DNS, TLS, timeout, reset.
  #
  # The server's state is unknown, which is why a create is not retried after one
  # unless it carried an Idempotency-Key.
  class TransportError < Error
    def initialize(message, cause: nil)
      super(message)
      @cause = cause
    end

    attr_reader :cause
  end

  # A structured error returned by the API.
  class APIError < Error
    attr_reader :status_code, :code, :message, :legacy_slug, :retry_after_seconds

    def initialize(status_code:, code:, message:, legacy_slug: nil, retry_after_seconds: nil)
      @status_code = status_code
      @code = code
      @message = message
      @legacy_slug = legacy_slug
      @retry_after_seconds = retry_after_seconds
      super("payzum: #{status_code} #{code}: #{message}")
    end

    # The typed code, or nil when the API sent one this version does not know.
    def known_code
      ErrorCode.known?(code) ? code : nil
    end

    def retryable?
      ErrorCode.retryable?(code)
    end
  end

  # The API sent a status this SDK version does not know.
  #
  # Deliberately not a ValidationError: the caller's input is fine, the server's
  # vocabulary changed, and guessing would be worse than failing.
  class UnknownStatusError < Error
    attr_reader :surface, :value

    def initialize(surface:, value:)
      @surface = surface
      @value = value
      super("payzum: unknown #{surface} status #{value.inspect}")
    end
  end

  # A webhook signature did not verify.
  #
  # An exception and never a boolean: a boolean can be ignored by accident.
  class SignatureError < Error
    MISSING_HEADER    = 'missing_header'
    BAD_SIGNATURE     = 'bad_signature'
    STALE_EVENT       = 'stale_event'
    MALFORMED_PAYLOAD = 'malformed_payload'

    attr_reader :reason

    def initialize(reason, message)
      @reason = reason
      super("payzum webhook signature: #{reason}: #{message}")
    end
  end
end
