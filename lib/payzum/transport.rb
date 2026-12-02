# frozen_string_literal: true

require 'net/http'
require 'uri'

module Payzum
  # A raw HTTP response. The body stays a String so signatures and decimal
  # amounts are never re-encoded on the way in.
  class Response
    attr_reader :status, :body, :headers

    def initialize(status, body, headers = {})
      @status = status
      @body = body
      @headers = headers.transform_keys { |key| key.to_s.downcase }
    end

    def header(name)
      headers[name.to_s.downcase]
    end

    # Seconds the server asked us to wait, when it said so.
    def retry_after
      value = header('retry-after')
      return nil if value.nil? || !value.match?(/\A\d+\z/)

      value.to_i
    end

    def idempotent_replay?
      header('x-payzum-idempotent-replay') == 'true'
    end
  end

  # The seam between the SDK and the network.
  #
  # Exists so callers can supply their own HTTP stack (Faraday, an instrumented
  # client, a proxy) and so tests run without sockets. A payment SDK with zero
  # runtime dependencies is a smaller supply-chain surface, which matters more
  # here than the convenience of a fluent HTTP library.
  class HTTPTransport
    MAX_BODY_BYTES = 8 * 1024 * 1024

    # ca_file lets a host application trust its own CA bundle — a corporate TLS
    # inspection proxy, or a test harness. Verification is never disabled.
    def initialize(ca_file: nil)
      @ca_file = ca_file
    end

    # Perform the request and return the raw response.
    #
    # Raises TransportError when no response came back at all — the client treats
    # that differently from an API error because the server's state is unknown.
    def call(method:, url:, headers:, body:, timeout:)
      uri = URI.parse(url)

      request = build_request(method, uri, headers, body)

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https',
                                                     open_timeout: [timeout, 10].min,
                                                     read_timeout: timeout,
                                                     write_timeout: timeout,
                                                     ca_file: @ca_file) do |http|
        # Never follow redirects: a redirect on an authenticated API call would
        # replay the API key at whatever host the redirect names.
        http.request(request)
      end

      text = response.body.to_s
      if text.bytesize > MAX_BODY_BYTES
        raise TransportError, 'payzum: response body exceeds 8 MiB'
      end

      Response.new(response.code.to_i, text, response.each_header.to_h)
    rescue Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED, Errno::ECONNRESET,
           SocketError, OpenSSL::SSL::SSLError => e
      raise TransportError.new("payzum: #{method} #{uri.path}: #{e.class}: #{e.message}", cause: e)
    end

    private

    def build_request(method, uri, headers, body)
      klass = case method
              when 'GET' then Net::HTTP::Get
              when 'POST' then Net::HTTP::Post
              when 'PUT' then Net::HTTP::Put
              when 'DELETE' then Net::HTTP::Delete
              else raise ValidationError.new('method', "unsupported HTTP method #{method}")
              end

      request = klass.new(uri.request_uri)
      headers.each { |key, value| request[key] = value }
      request.body = body if body

      request
    end
  end
end
