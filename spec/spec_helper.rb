# frozen_string_literal: true

require 'json'
require 'digest'
require 'payzum'

# Records requests and replays a scripted response queue, so no spec opens a
# socket.
class FakeTransport
  attr_reader :calls

  def initialize(responses: [], errors: [])
    @responses = responses
    @errors = errors
    @calls = []
  end

  def call(method:, url:, headers:, body:, timeout:)
    @calls << { method: method, url: url, headers: headers, body: body, timeout: timeout }
    index = @calls.length - 1

    raise @errors[index] if index < @errors.length && @errors[index]

    @responses[index] || Payzum::Response.new(200, '{}', {})
  end
end

# Shared helpers for the suite.
module SpecHelpers
  KEYS = 'k' * 64

  def client(transport, **options)
    Payzum::Payzum.new(KEYS, transport: transport,
                             sleeper: ->(seconds) { sleeps << seconds },
                             **options)
  end

  def sleeps
    @sleeps ||= []
  end

  def reset_sleeps
    @sleeps = []
  end

  def json_response(status, body)
    Payzum::Response.new(status, body.is_a?(String) ? body : JSON.generate(body),
                         'content-type' => 'application/json')
  end

  def error_response(status, code, headers = {})
    Payzum::Response.new(status, JSON.generate(statusCode: status, code: code, message: 'x'), headers)
  end

  def created_invoice(id = 'pzi_x')
    json_response(201, payment_id: id, payment_status: 'waiting',
                       invoice_url: "https://checkout.example/#{id}", pay_currency: nil)
  end

  def corpus
    @corpus ||= JSON.parse(File.read(File.join(__dir__, '..', 'testdata', 'webhook-signatures.json')))
  end
end
