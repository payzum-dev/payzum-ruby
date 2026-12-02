# frozen_string_literal: true

module Payzum
  module Resources
    # The buyer surface. Its amounts are decimal strings end to end, which is what
    # makes it the exact source for a settled amount.
    class Invoices
      INVOICE_ID = /\Apzi_[a-z0-9]{24,32}\z/

      # Buyer-surface fields, camelCase on the wire unlike the merchant surface.
      InvoiceStatus = Struct.new(:id, :status, :pay_address, :pay_amount, :pay_currency,
                                 :price_amount, :price_currency, :amount_received,
                                 :amount_remaining, :expires_at, :paid_at, :raw,
                                 keyword_init: true)

      def initialize(client)
        @client = client
      end

      def status(payment_id)
        unless INVOICE_ID.match?(payment_id.to_s)
          raise ValidationError.new('paymentID', 'must look like "pzi_" followed by 24-32 lowercase alphanumerics')
        end

        body = @client.request(method: 'GET', path: "/v1/invoices/#{payment_id}/status", authenticated: false)

        canonical = ::Payzum::Status.from_buyer(body['status'].to_s)

        InvoiceStatus.new(
          id: body['id'].to_s.empty? ? payment_id : body['id'],
          status: canonical,
          pay_address: body['payAddress'],
          pay_amount: body['payAmount'],
          pay_currency: body['payCurrency'],
          price_amount: body['priceAmount'],
          price_currency: body['priceCurrency'],
          amount_received: body['amountReceived'],
          amount_remaining: body['amountRemaining'],
          expires_at: body['expiresAt'],
          paid_at: body['paidAt'],
          raw: body
        )
      end
    end
  end
end
