# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Payzum::Verifier do
  include SpecHelpers

  let(:verifier) { described_class.new(corpus['secret'], replay_window: corpus['replay_window_seconds']) }
  let(:fixed_now) { 1_788_000_000 }

  schemes = {
    'payment_ipn' => ['verify_payment_ipn', 'x-nowpayments-sig', true],
    'mass_payout' => ['verify_mass_payout', 'X-Payzum-Signature', true],
    'coinpayments_ipn' => ['verify_coinpayments_ipn', 'HMAC', false]
  }

  schemes.each do |scheme, (method, header, timed)|
    context "with #{scheme}" do
      it 'matches every vector in the shared corpus' do
        corpus['schemes'][scheme]['cases'].each do |test_case|
          headers = { header => test_case['signature'] }

          result = begin
            if timed
              verifier.public_send(method, test_case['body'], headers,
                                   now: fixed_now)
            else
              verifier.public_send(method, test_case['body'], headers)
            end
            true
          rescue Payzum::SignatureError
            false
          end

          expect(result).to eq(test_case['valid']), "case #{test_case['name']} expected valid=#{test_case['valid']}"
        end
      end

      it 'matches every replay vector' do
        corpus['schemes'][scheme]['replay_cases'].each do |test_case|
          headers = { header => test_case['signature'] }
          result = begin
            if timed
              verifier.public_send(method, test_case['body'], headers,
                                   now: test_case['now'])
            else
              verifier.public_send(method, test_case['body'], headers)
            end
            true
          rescue Payzum::SignatureError
            false
          end

          expect(result).to eq(test_case['accept']), "case #{test_case['name']}"
        end
      end
    end
  end

  it 'keeps the fixture in step with payzum-openapi' do
    upstream = File.join(__dir__, '..', '..', 'payzum-openapi', 'vectors', 'webhook-signatures.json')
    skip 'payzum-openapi is not checked out next to this repo' unless File.exist?(upstream)

    expect(Digest::SHA256.file(File.join(__dir__, '..', 'testdata', 'webhook-signatures.json')).hexdigest)
      .to eq(Digest::SHA256.file(upstream).hexdigest)
  end

  it 'rejects the mass-payout header for a payment IPN' do
    valid = corpus['schemes']['payment_ipn']['cases'][0]
    headers = { 'X-Payzum-Signature' => valid['signature'] }

    expect { verifier.verify_payment_ipn(valid['body'], headers, now: fixed_now) }
      .to raise_error(Payzum::SignatureError) { |error| expect(error.reason).to eq(Payzum::SignatureError::MISSING_HEADER) }
  end

  it 'rejects a SHA-256 signature on the SHA-512 verifier' do
    payout = corpus['schemes']['mass_payout']['cases'][0]
    headers = { 'x-nowpayments-sig' => payout['signature'] }

    expect { verifier.verify_payment_ipn(payout['body'], headers, now: fixed_now) }
      .to raise_error(Payzum::SignatureError)
  end

  it 'accepts the three header spellings, including the CGI form' do
    valid = corpus['schemes']['payment_ipn']['cases'][0]

    %w[X-NowPayments-Sig x-nowpayments-sig HTTP_X_NOWPAYMENTS_SIG].each do |spelling|
      expect { verifier.verify_payment_ipn(valid['body'], { spelling => valid['signature'] }, now: fixed_now) }
        .not_to raise_error
    end
  end

  it 'reads the event id case-insensitively' do
    expect(verifier.event_id('X-Payzum-Event-Id' => 'ipn_abc')).to eq('ipn_abc')
  end

  it 'rejects a header that disagrees with the signed event id' do
    payload = { 'payment_status' => 'finished', 'event_at' => fixed_now, 'event_id' => 'ipn_signed' }
    body = JSON.generate(payload)
    signature = OpenSSL::HMAC.hexdigest('SHA512', corpus['secret'], body)

    expect do
      verifier.verify_payment_ipn(body, { 'x-nowpayments-sig' => signature, 'x-payzum-event-id' => 'ipn_forged' },
                                  now: fixed_now)
    end.to raise_error(Payzum::SignatureError) { |error| expect(error.reason).to eq(Payzum::SignatureError::BAD_SIGNATURE) }
  end

  it 'reads the signed event id from any of the three field names' do
    expect(verifier.event_id_from_payload('event_id' => 'a')).to eq('a')
    expect(verifier.event_id_from_payload('eventId' => 'b')).to eq('b')
    expect(verifier.event_id_from_payload('ipn_id' => 'c')).to eq('c')
    expect(verifier.event_id_from_payload({})).to be_nil
  end

  it 'types the five IPN event types' do
    expect(described_class::IPN_EVENT_TYPES.length).to eq(5)
    expect(described_class::IPN_EVENT_TYPES).to include('wrong_token_received', 'suspicious_token_received')
    expect(described_class::IPN_EVENT_TYPES).not_to include('invoice.partial')
  end

  it 'rejects an empty secret and a non-positive window' do
    expect { described_class.new('') }.to raise_error(Payzum::SignatureError)
    expect { described_class.new('secret', replay_window: 0) }.to raise_error(Payzum::SignatureError)
  end

  it 'rejects a payload with no timestamp' do
    body = JSON.generate('payment_status' => 'finished')
    signature = OpenSSL::HMAC.hexdigest('SHA512', corpus['secret'], body)

    expect { verifier.verify_payment_ipn(body, { 'x-nowpayments-sig' => signature }, now: fixed_now) }
      .to raise_error(Payzum::SignatureError) { |error| expect(error.reason).to eq(Payzum::SignatureError::MALFORMED_PAYLOAD) }
  end
end
