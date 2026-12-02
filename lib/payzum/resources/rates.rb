# frozen_string_literal: true

module Payzum
  module Resources
    # The public estimate and minimum-amount endpoints. Both unauthenticated.
    class Rates
      def initialize(client)
        @client = client
      end

      # Convert an amount between two currencies.
      def estimate(amount:, from:, to:)
        validate_amount(amount)
        validate_currencies(from, to)

        @client.request(method: 'GET', path: '/v1/estimate', authenticated: false,
                        query: { amount: amount, currency_from: from, currency_to: to })
      end

      # The minimum amount for a currency pair.
      #
      # The endpoint ignores the network — `eth` reports the mainnet minimum even
      # when the cheapest chain is 20x lower — so treat it as a floor.
      def min_amount(from:, to:)
        validate_currencies(from, to)

        @client.request(method: 'GET', path: '/v1/min-amount', authenticated: false,
                        query: { currency_from: from, currency_to: to })
      end

      private

      def validate_amount(amount)
        raise ValidationError.new('amount', 'is required') if amount.to_s.empty?
        return if Json.positive_decimal?(amount.to_s)

        raise ValidationError.new('amount', 'must be a positive decimal string')
      end

      def validate_currencies(from, to)
        return unless from.to_s.empty? || to.to_s.empty?

        raise ValidationError.new('currency', 'from and to are required')
      end
    end
  end
end
