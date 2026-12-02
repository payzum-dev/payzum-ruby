# frozen_string_literal: true

require 'uri'

module Payzum
  module Resources
    # Invoices on the merchant surface.
    class Payments
      # The 201 carries no checkout URL when the gateway has no checkout base
      # configured. The draft still exists; read it by payment_id.
      class MissingInvoiceURL < Error; end

      # The pagination envelope. Pagination is page (zero-based) plus limit, not
      # an offset; drafts with pay_currency "all" that nobody resolved are not
      # listed.
      PaymentPage = Struct.new(:items, :limit, :page, :pages_count, :total, keyword_init: true)

      def initialize(client)
        @client = client
      end

      # Create an invoice.
      #
      # Amounts are accepted as strings so nothing is rounded on the way in.
      # pay_currency accepts an NP code (usdttrc20), a bare symbol combined with
      # network, or "all" to let the buyer pick.
      def create(price_amount:, price_currency:, pay_currency:, pricing_mode: 'fiat',
                 order_id: nil, order_description: nil, network: nil,
                 ipn_callback_url: nil, success_url: nil, cancel_url: nil,
                 idempotency_key: nil)
        unless %w[fiat direct].include?(pricing_mode)
          raise ValidationError.new('pricingMode', 'must be "fiat" or "direct"')
        end

        # The API rejects this combination with INVALID_REQUEST; catching it here
        # saves a round trip and names the problem plainly.
        if pricing_mode == 'direct' && pay_currency == 'all'
          raise ValidationError.new('payCurrency',
                                    'pricing_mode "direct" cannot be combined with pay_currency "all"')
        end

        require_positive_amount('priceAmount', price_amount)
        raise ValidationError.new('priceCurrency', 'is required') if price_currency.to_s.empty?
        raise ValidationError.new('payCurrency', 'is required') if pay_currency.to_s.empty?

        require_https('ipnCallbackURL', ipn_callback_url)
        require_https('successURL', success_url)
        require_https('cancelURL', cancel_url)

        payload = {
          'price_amount' => price_amount,
          'price_currency' => price_currency,
          'pay_currency' => pay_currency,
          'pricing_mode' => pricing_mode
        }

        {
          'order_id' => order_id,
          'order_description' => order_description,
          'network' => network,
          'ipn_callback_url' => ipn_callback_url,
          'success_url' => success_url,
          'cancel_url' => cancel_url
        }.each { |key, value| payload[key] = value unless value.nil? || value.to_s.empty? }

        created = @client.create_payment(payload, idempotency_key)

        # A 201 without a checkout URL is a real state, not a success.
        if created['invoice_url'].to_s.empty?
          raise MissingInvoiceURL, "payzum: invoice has no invoice_url (payment_id #{created['payment_id']})"
        end

        created
      end

      # Read one invoice by Payzum payment_id or by your own order_id.
      def get(id_or_order_id)
        raise ValidationError.new('idOrOrderID', 'is required') if id_or_order_id.to_s.empty?

        @client.request(method: 'GET',
                        path: "/v1/payment/#{URI.encode_www_form_component(id_or_order_id)}")
      end

      # List invoices, newest first by default.
      #
      # An empty options hash means the defaults; anything else is validated
      # strictly, because the server silently falls back to created_at for an
      # unrecognised sortBy.
      def list(limit: 10, page: 0, sort_by: 'created_at', order_by: 'desc')
        raise ValidationError.new('limit', 'must be between 1 and 100') unless (1..100).cover?(limit)
        raise ValidationError.new('page', 'is zero-based and cannot be negative') if page.negative?

        unless %w[created_at updated_at].include?(sort_by)
          raise ValidationError.new('sortBy', 'must be "created_at" or "updated_at"')
        end

        unless %w[asc desc].include?(order_by)
          raise ValidationError.new('orderBy', 'must be "asc" or "desc"')
        end

        body = @client.request(method: 'GET', path: '/v1/payment',
                               query: { limit: limit, page: page, sortBy: sort_by, orderBy: order_by })

        PaymentPage.new(
          items: body['data'] || [],
          limit: to_int(body['limit']),
          page: to_int(body['page']),
          pages_count: to_int(body['pagesCount']),
          total: to_int(body['total'])
        )
      end

      private

      def require_positive_amount(field, amount)
        raise ValidationError.new(field, 'is required') if amount.to_s.empty?
        return if Json.positive_decimal?(amount.to_s)

        raise ValidationError.new(field, 'must be a positive decimal string')
      end

      def require_https(field, value)
        return if value.nil? || value.to_s.empty?

        parsed = URI.parse(value)
        raise ValidationError.new(field, 'must be an absolute https URL') unless parsed.scheme == 'https'
      rescue URI::InvalidURIError
        raise ValidationError.new(field, 'must be an absolute https URL')
      end

      def to_int(value)
        case value
        when String then value.to_i
        when Integer then value
        else 0
        end
      end
    end
  end
end
