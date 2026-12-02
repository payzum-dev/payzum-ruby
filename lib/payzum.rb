# frozen_string_literal: true

require 'json'

require_relative 'payzum/version'
require_relative 'payzum/errors'
require_relative 'payzum/json'
require_relative 'payzum/status'
require_relative 'payzum/config'
require_relative 'payzum/transport'
require_relative 'payzum/webhooks'
require_relative 'payzum/client'
require_relative 'payzum/resources/payments'
require_relative 'payzum/resources/invoices'
require_relative 'payzum/resources/currencies'
require_relative 'payzum/resources/rates'

# Official Ruby SDK for the Payzum crypto payment API.
#
#   payzum = Payzum::Payzum.new(ENV.fetch('PAYZUM_API_KEY'))
#
#   invoice = payzum.payments.create(
#     price_amount: '49.99',
#     price_currency: 'usd',
#     pay_currency: 'all',        # let the buyer choose
#     order_id: 'ORDER-12345'
#   )
#   redirect_to invoice['invoice_url']
#
# And in the webhook handler, against the RAW body:
#
#   payload = payzum.webhooks(secret).verify_payment_ipn(request.raw_post, request.headers)
#
# The dangerous parts — signature verification, exact decimals, the retry policy
# — are owned here so integrators do not implement them differently.
module Payzum
  # Entry point.
  #
  # The resources are reached through readers, not writable attributes, so the
  # object cannot be reshaped from the outside.
  class Payzum
    attr_reader :payments, :invoices, :currencies, :rates, :config

    def initialize(api_key, base_url: Config::PRODUCTION, timeout: Config::DEFAULT_TIMEOUT,
                   max_retries: Config::DEFAULT_MAX_RETRIES, transport: nil, sleeper: nil)
      @config = Config.new(api_key, base_url: base_url, timeout: timeout, max_retries: max_retries)
      @client = Client.new(@config, transport: transport, sleeper: sleeper)

      @payments = Resources::Payments.new(@client)
      @invoices = Resources::Invoices.new(@client)
      @currencies = Resources::Currencies.new(@client)
      @rates = Resources::Rates.new(@client)
    end

    # Point the SDK at staging, which has isolated data and separate API keys.
    def self.sandbox(api_key, **options)
      new(api_key, base_url: Config::SANDBOX, **options)
    end

    # Webhook verifier for the given signing secret.
    #
    # The secret is shown once, at merchant creation or rotation, and is separate
    # from the API key.
    def webhooks(secret, replay_window: Verifier::DEFAULT_REPLAY_WINDOW)
      Verifier.new(secret, replay_window: replay_window)
    end

    # API diagnostics (GET /v1/status). Public — useful as a connectivity probe
    # before blaming your own network. (/health exists separately for the
    # platform's own probes and is deliberately not exposed here.)
    def health
      @client.request(method: 'GET', path: '/v1/status', authenticated: false)
    end

    # Seconds to wait before the first safe retry of a create call.
    def consistency_window
      Client.consistency_window
    end
  end
end
