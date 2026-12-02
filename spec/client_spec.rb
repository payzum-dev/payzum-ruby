# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Payzum::Client do
  include SpecHelpers

  before { reset_sleeps }

  it 'retries a retryable code and then succeeds' do
    transport = FakeTransport.new(responses: [
                                    error_response(500, 'INTERNAL_ERROR'),
                                    json_response(200, { data: [], limit: 10, page: 0, pagesCount: 0, total: 0 })
                                  ])

    page = client(transport).payments.list

    expect(page.total).to eq(0)
    expect(transport.calls.length).to eq(2)
  end

  it 'does not retry QUOTA_EXCEEDED, even though it is a 429' do
    transport = FakeTransport.new(responses: [error_response(429, 'QUOTA_EXCEEDED')])

    expect { client(transport).payments.list }.to raise_error(Payzum::APIError) do |error|
      expect(error.retryable?).to be(false)
    end
    expect(transport.calls.length).to eq(1)
  end

  it 'retries RATE_PROVIDER_DOWN' do
    transport = FakeTransport.new(responses: [
                                    error_response(503, 'RATE_PROVIDER_DOWN'),
                                    json_response(200, { estimated_amount: '1' })
                                  ])

    client(transport).rates.estimate(amount: '10.00', from: 'usd', to: 'usdcmatic')

    expect(transport.calls.length).to eq(2)
  end

  it 'honours Retry-After over exponential backoff' do
    transport = FakeTransport.new(responses: [
                                    error_response(429, 'RATE_LIMIT_EXCEEDED', 'retry-after' => '60'),
                                    json_response(200, { status: 'ok' })
                                  ])

    client(transport).health

    expect(sleeps.first).to be >= 60
  end

  it 'clamps an absurd Retry-After instead of overflowing' do
    transport = FakeTransport.new(responses: [
                                    error_response(429, 'RATE_LIMIT_EXCEEDED', 'retry-after' => '999999999999'),
                                    json_response(200, { status: 'ok' })
                                  ])

    client(transport).health

    expect(sleeps.first).to be_between(0, described_class::MAX_BACKOFF + 1)
  end

  it 'never retries a create without an idempotency key' do
    transport = FakeTransport.new(responses: [error_response(500, 'INTERNAL_ERROR')])

    expect do
      client(transport).payments.create(price_amount: '1.00', price_currency: 'usd', pay_currency: 'all')
    end.to raise_error(Payzum::APIError)

    expect(transport.calls.length).to eq(1)
    expect(sleeps).to be_empty
  end

  it 'retries a create with a key, after the consistency window, with the same body' do
    transport = FakeTransport.new(responses: [error_response(500, 'INTERNAL_ERROR'), created_invoice])

    client(transport).payments.create(price_amount: '1.00', price_currency: 'usd', pay_currency: 'all',
                                      idempotency_key: 'order-1')

    expect(transport.calls.length).to eq(2)
    expect(transport.calls[0][:headers]['Idempotency-Key']).to eq('order-1')
    expect(sleeps.first).to be >= described_class::CONSISTENCY_WINDOW
    expect(transport.calls[1][:body]).to eq(transport.calls[0][:body])
  end

  it 'does not retry a transport failure on create' do
    transport = FakeTransport.new(errors: [Payzum::TransportError.new('timeout')])

    expect do
      client(transport).payments.create(price_amount: '1.00', price_currency: 'usd', pay_currency: 'all')
    end.to raise_error(Payzum::TransportError)

    expect(transport.calls.length).to eq(1)
  end

  it 'wraps a non-JSON error body in an APIError with the UNKNOWN code' do
    transport = FakeTransport.new(responses: [Payzum::Response.new(502, '<html>bad gateway</html>', {})])

    expect { client(transport).payments.get('x') }.to raise_error(Payzum::APIError) do |error|
      expect(error.code).to eq('UNKNOWN')
      expect(error.status_code).to eq(502)
    end
  end

  it 'surfaces an unknown code instead of swallowing it' do
    transport = FakeTransport.new(responses: [error_response(400, 'SOMETHING_NEW')])

    expect { client(transport).payments.get('x') }.to raise_error(Payzum::APIError) do |error|
      expect(error.code).to eq('SOMETHING_NEW')
      expect(error.known_code).to be_nil
    end
  end

  it 'reads the buyer legacy slug from the wire' do
    transport = FakeTransport.new(responses: [
                                    json_response(404, statusCode: 404, code: 'PAYMENT_NOT_FOUND',
                                                       error: 'invalid_invoice_id', message: 'nope')
                                  ])

    expect { client(transport).payments.get('x') }.to raise_error(Payzum::APIError) do |error|
      expect(error.legacy_slug).to eq('invalid_invoice_id')
    end
  end

  it 'sends no API key on public endpoints and no Content-Type without a body' do
    transport = FakeTransport.new(responses: [json_response(200, status: 'ok')])

    client(transport).health

    expect(transport.calls.first[:headers]).not_to have_key('x-api-key')
    expect(transport.calls.first[:headers]).not_to have_key('Content-Type')
    expect(transport.calls.first[:url]).to end_with('/v1/status')
  end

  it 'identifies itself in the User-Agent' do
    transport = FakeTransport.new(responses: [json_response(200, status: 'ok')])

    client(transport).health

    expect(transport.calls.first[:headers]['User-Agent']).to eq("payzum-ruby/#{Payzum::VERSION}")
  end

  it 'rejects a short key, plain http, a sub-second timeout and a negative retry budget' do
    expect { Payzum::Config.new('too-short') }.to raise_error(Payzum::ValidationError)
    expect { Payzum::Config.new('k' * 32) }.not_to raise_error
    expect { Payzum::Config.new('k' * 64, base_url: 'http://merchant.payzum.com') }.to raise_error(Payzum::ValidationError)
    expect { Payzum::Config.new('k' * 64, timeout: 0.5) }.to raise_error(Payzum::ValidationError)
    expect { Payzum::Config.new('k' * 64, max_retries: -1) }.to raise_error(Payzum::ValidationError)
  end

  it 'points sandbox at staging' do
    payzum = Payzum::Payzum.sandbox('k' * 64, transport: FakeTransport.new)

    expect(payzum.config.base_url).to eq('https://staging.payzum.com')
    expect(payzum.consistency_window).to eq(60)
  end
end
