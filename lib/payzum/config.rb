# frozen_string_literal: true

module Payzum
  # Client configuration, validated once at construction.
  class Config
    PRODUCTION = 'https://merchant.payzum.com'
    SANDBOX    = 'https://staging.payzum.com'

    DEFAULT_TIMEOUT     = 30
    DEFAULT_MAX_RETRIES = 3

    attr_reader :api_key, :base_url, :timeout, :max_retries

    def initialize(api_key, base_url: PRODUCTION, timeout: DEFAULT_TIMEOUT, max_retries: DEFAULT_MAX_RETRIES)
      @api_key = api_key
      @base_url = base_url
      @timeout = timeout
      @max_retries = max_retries

      validate!
    end

    def self.sandbox(api_key, **options)
      new(api_key, base_url: SANDBOX, **options)
    end

    private

    def validate!
      # The server checks length >= 32 and nothing else — no hex, no fixed 64.
      # Being stricter here would reject keys the API accepts.
      unless api_key.is_a?(String) && api_key.length >= 32
        raise ValidationError.new('apiKey', 'must be at least 32 characters; keys come from Dashboard → Settings → API Keys')
      end

      unless base_url.is_a?(String) && base_url.start_with?('https://')
        raise ValidationError.new('baseURL', 'must be https — the API key travels in a header')
      end

      raise ValidationError.new('timeout', 'must be at least 1 second') unless timeout.is_a?(Numeric) && timeout >= 1
      raise ValidationError.new('maxRetries', 'cannot be negative') unless max_retries.is_a?(Integer) && max_retries >= 0
    end
  end
end
