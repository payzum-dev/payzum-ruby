# frozen_string_literal: true

module Payzum
  module Resources
    # The platform-wide catalogue.
    #
    # It is not a merchant's allowlist: no endpoint exposes that outside a draft, so
    # an integration must not build its own coin picker from this list.
    class Currencies
      # One (asset, chain) pair. Always read the detailed form: the flat
      # `currencies` array loses the chain, so `eth` appears four times — Arbitrum,
      # Base, Ethereum, Optimism — with no way to tell them apart.
      Currency = Struct.new(:code, :symbol, :network, :standard, :min_amount_usd,
                            :decimals, :contract_address, keyword_init: true)

      def initialize(client)
        @client = client
        @mutex = Mutex.new
        @cached = nil
      end

      def list
        cached = @mutex.synchronize { @cached }
        return cached.map(&:dup) if cached

        body = @client.request(method: 'GET', path: '/v1/currencies', authenticated: false)

        currencies = Array(body['currencies_detailed']).filter_map do |entry|
          next unless entry.is_a?(Hash)

          Currency.new(
            code: entry['code'],
            symbol: entry['symbol'],
            network: entry['chain'],
            standard: entry['standard'],
            min_amount_usd: entry['min_amount_usd'],
            decimals: entry['decimals'],
            contract_address: entry['contract_address']
          )
        end.freeze

        @mutex.synchronize { @cached = currencies }

        currencies.map(&:dup)
      end

      def find(code)
        list.find { |currency| currency.code == code }
      end

      def on_chain(network)
        list.select { |currency| currency.network == network }
      end

      def invalidate
        @mutex.synchronize { @cached = nil }
      end
    end
  end
end
