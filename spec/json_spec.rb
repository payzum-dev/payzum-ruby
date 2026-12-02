# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Payzum::Json do
  it 'keeps every digit when decoding' do
    decoded = described_class.decode_lossless('{"pay_amount":0.123456789012345678,"actually_paid":12345678901234567890}')

    expect(decoded['pay_amount']).to eq('0.123456789012345678')
    expect(decoded['actually_paid']).to eq('12345678901234567890')
  end

  it 'leaves digits inside strings alone' do
    decoded = described_class.decode_lossless('{"order_id":"ORDER-12345","desc":"say \"42\" now","amount":1.5}')

    expect(decoded['order_id']).to eq('ORDER-12345')
    expect(decoded['desc']).to eq('say "42" now')
    expect(decoded['amount']).to eq('1.5')
  end

  it 'rejects malformed JSON' do
    expect { described_class.decode_lossless('{') }.to raise_error(Payzum::ValidationError)
    expect { described_class.decode_lossless('[1,2]') }.to raise_error(Payzum::ValidationError)
  end

  it 'emits the named field as an exact JSON number and leaves lookalikes quoted' do
    body = described_class.encode_with_exact_numbers(
      { 'price_amount' => '0.123456789012345678', 'order_id' => 'ORDER-49.99' }, ['price_amount']
    )

    expect(body).to include('"price_amount":0.123456789012345678')
    expect(body).not_to include('"price_amount":"')
    expect(body).to include('"order_id":"ORDER-49.99"')
  end

  it 'refuses to emit an amount that is not a plain decimal' do
    ['1,"admin":true', '1 ', '1_000', '0x1p-2', 'NaN', 'Infinity', ''].each do |amount|
      expect do
        described_class.encode_with_exact_numbers({ 'price_amount' => amount }, ['price_amount'])
      end.to raise_error(Payzum::ValidationError), "#{amount.inspect} must be rejected"
    end
  end

  it 'refuses a nested payload, which would make the unquoting ambiguous' do
    expect do
      described_class.encode_with_exact_numbers({ 'metadata' => { 'price_amount' => '1' } }, ['price_amount'])
    end.to raise_error(Payzum::ValidationError)
  end

  it 'accepts integers and multi-digit amounts' do
    expect(described_class.encode_with_exact_numbers({ 'price_amount' => 4999 }, ['price_amount']))
      .to include('"price_amount":4999')
    expect(described_class.encode_with_exact_numbers({ 'price_amount' => '12345678901234567890' }, ['price_amount']))
      .to include('"price_amount":12345678901234567890')
  end

  it 'distinguishes zero from positive only on the mantissa' do
    expect(described_class.positive_decimal?('0e10')).to be(false)
    expect(described_class.positive_decimal?('49.99')).to be(true)
    expect(described_class.positive_decimal?('-1')).to be(false)
    expect(described_class.positive_decimal?('0.0')).to be(false)
  end
end

RSpec.describe Payzum::Status do
  it 'maps the merchant surface strictly' do
    expect(described_class.from_merchant('finished')).to eq('finished')
    expect { described_class.from_merchant('unconfirmed') }.to raise_error(Payzum::UnknownStatusError)
  end

  it 'maps the buyer surface' do
    expect(described_class.from_buyer('pending')).to eq('waiting')
    expect(described_class.from_buyer('partial')).to eq('partially_paid')
    expect(described_class.from_buyer('paid')).to eq('finished')
    expect(described_class.from_buyer('overpaid')).to eq('finished')
    expect(described_class.from_buyer('cancelled')).to eq('failed')
    expect { described_class.from_buyer('teleported') }.to raise_error(Payzum::UnknownStatusError)
  end

  it 'knows terminality and payment' do
    expect(described_class.terminal?('finished')).to be(true)
    expect(described_class.terminal?('waiting')).to be(false)
    expect(described_class.paid?('finished')).to be(true)
    expect(described_class.paid?('partially_paid')).to be(false)
  end

  it 'exposes the five canonical statuses' do
    expect(described_class::ALL.length).to eq(5)
  end
end

RSpec.describe Payzum::ErrorCode do
  it 'defines sixteen codes, exactly three retryable, and never QUOTA_EXCEEDED' do
    expect(described_class::ALL.length).to eq(16)
    expect(described_class::RETRYABLE.length).to eq(3)
    expect(described_class.retryable?('QUOTA_EXCEEDED')).to be(false)
    expect(described_class.retryable?('RATE_LIMIT_EXCEEDED')).to be(true)
  end
end
