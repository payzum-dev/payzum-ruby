# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'resources' do
  include SpecHelpers

  before { reset_sleeps }

  describe Payzum::Resources::Payments do
    it 'posts the required fields and returns the created invoice' do
      transport = FakeTransport.new(responses: [created_invoice])
      payzum = client(transport)

      invoice = payzum.payments.create(price_amount: '49.99', price_currency: 'usd',
                                       pay_currency: 'all', order_id: 'conf-draft-1')

      expect(invoice['payment_id']).to eq('pzi_x')
      body = transport.calls.first[:body]
      expect(body).to include('"price_amount":49.99')
      expect(body).to include('"order_id":"conf-draft-1"')
      expect(transport.calls.first[:headers]['x-api-key']).to eq(SpecHelpers::KEYS)
    end

    it 'rejects direct pricing with pay_currency all, a bad mode and bad amounts' do
      payzum = client(FakeTransport.new)

      expect do
        payzum.payments.create(price_amount: '1', price_currency: 'usd', pay_currency: 'all', pricing_mode: 'direct')
      end.to raise_error(Payzum::ValidationError)

      expect do
        payzum.payments.create(price_amount: '1', price_currency: 'usd', pay_currency: 'all', pricing_mode: 'drect')
      end.to raise_error(Payzum::ValidationError)

      %w[0 0.00 NaN Inf +1 1000x].each do |amount|
        expect do
          payzum.payments.create(price_amount: amount, price_currency: 'usd', pay_currency: 'all')
        end.to raise_error(Payzum::ValidationError), "#{amount} must be rejected"
      end
    end

    it 'reports a 201 without a checkout URL as an error' do
      transport = FakeTransport.new(responses: [json_response(201, payment_id: 'pzi_x', invoice_url: nil)])
      payzum = client(transport)

      expect do
        payzum.payments.create(price_amount: '1', price_currency: 'usd', pay_currency: 'all')
      end.to raise_error(Payzum::Resources::Payments::MissingInvoiceURL, /pzi_x/)
    end

    it 'requires https callback URLs' do
      payzum = client(FakeTransport.new)

      expect do
        payzum.payments.create(price_amount: '1', price_currency: 'usd', pay_currency: 'all',
                               ipn_callback_url: 'http://insecure.example/hook')
      end.to raise_error(Payzum::ValidationError)
    end

    it 'validates the list arguments locally' do
      payzum = client(FakeTransport.new)

      expect { payzum.payments.list(limit: 0) }.to raise_error(Payzum::ValidationError)
      expect { payzum.payments.list(limit: 101) }.to raise_error(Payzum::ValidationError)
      expect { payzum.payments.list(page: -1) }.to raise_error(Payzum::ValidationError)
      expect { payzum.payments.list(sort_by: 'nonsense') }.to raise_error(Payzum::ValidationError)
      expect { payzum.payments.list(order_by: 'sideways') }.to raise_error(Payzum::ValidationError)
    end

    it 'parses the pagination envelope' do
      transport = FakeTransport.new(responses: [
                                      json_response(200, data: [{ payment_id: 'pzi_a' }], limit: '10',
                                                         page: '0', pagesCount: '2', total: '2')
                                    ])

      page = client(transport).payments.list

      expect(page.items.length).to eq(1)
      expect(page.total).to eq(2)
      expect(page.pages_count).to eq(2)
      expect(page.limit).to eq(10)
    end
  end

  describe Payzum::Resources::Invoices do
    it 'maps the camelCase buyer surface' do
      transport = FakeTransport.new(responses: [
                                      json_response(200, id: 'pzi_aaaaaaaaaaaaaaaaaaaaaaaa', status: 'overpaid',
                                                         payAmount: '49.99', payCurrency: 'usdcmatic',
                                                         amountReceived: '50.00')
                                    ])

      invoice = client(transport).invoices.status('pzi_aaaaaaaaaaaaaaaaaaaaaaaa')

      expect(invoice.status).to eq('finished')
      expect(invoice.pay_amount).to eq('49.99')
      expect(invoice.amount_received).to eq('50.00')
      expect(invoice.pay_currency).to eq('usdcmatic')
      expect(transport.calls.first[:headers]).not_to have_key('x-api-key')
    end

    it 'rejects a malformed id and an unknown status' do
      payzum = client(FakeTransport.new)

      %w[not-an-id pzi_short pzi_UPPERaaaaaaaaaaaaaaaaaaaa].each do |id|
        expect { payzum.invoices.status(id) }.to raise_error(Payzum::ValidationError)
      end

      transport = FakeTransport.new(responses: [json_response(200, status: 'teleported')])
      expect { client(transport).invoices.status('pzi_aaaaaaaaaaaaaaaaaaaaaaaa') }
        .to raise_error(Payzum::UnknownStatusError)
    end
  end

  describe Payzum::Resources::Currencies do
    it 'reads currencies_detailed and caches a copy' do
      transport = FakeTransport.new(responses: [
                                      json_response(200, currencies: [],
                                                         currencies_detailed: [
                                                           { code: 'usdcmatic', symbol: 'usdc', chain: 'matic',
                                                             standard: 'erc20', min_amount_usd: '2', decimals: '6' },
                                                           { code: 'usdcbase', symbol: 'usdc', chain: 'base',
                                                             standard: 'erc20', min_amount_usd: '2', decimals: '6' }
                                                         ])
                                    ])
      payzum = client(transport)

      found = payzum.currencies.find('usdcbase')
      expect(found.network).to eq('base')
      expect(found.symbol).to eq('usdc')
      expect(payzum.currencies.on_chain('matic').length).to eq(1)
      expect(payzum.currencies.find('nope')).to be_nil

      # A caller mutating the returned structs must not corrupt the cache.
      payzum.currencies.list.first.network = 'MUTATED'
      expect(payzum.currencies.list.first.network).to eq('matic')

      expect(transport.calls.length).to eq(1)
      expect(transport.calls.first[:headers]).not_to have_key('x-api-key')

      payzum.currencies.invalidate
      payzum.currencies.list
      expect(transport.calls.length).to eq(2)
    end
  end

  describe Payzum::Resources::Rates do
    it 'calls estimate and min-amount unauthenticated' do
      transport = FakeTransport.new(responses: [
                                      json_response(200, estimated_amount: '1'),
                                      json_response(200, min_amount: '2')
                                    ])
      payzum = client(transport)

      expect(payzum.rates.estimate(amount: '49.99', from: 'usd', to: 'usdcmatic')['estimated_amount']).to eq('1')
      expect(payzum.rates.min_amount(from: 'usd', to: 'usdcmatic')['min_amount']).to eq('2')
      expect(transport.calls.first[:headers]).not_to have_key('x-api-key')
    end

    it 'rejects a non-decimal amount before it reaches the query string' do
      payzum = client(FakeTransport.new)

      expect { payzum.rates.estimate(amount: 'NaN', from: 'usd', to: 'usdcmatic') }
        .to raise_error(Payzum::ValidationError)
      expect { payzum.rates.min_amount(from: '', to: 'usdcmatic') }.to raise_error(Payzum::ValidationError)
    end
  end
end
