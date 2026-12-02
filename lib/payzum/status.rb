# frozen_string_literal: true

module Payzum
  # One canonical payment status, mapped from the two vocabularies the API uses.
  #
  # The merchant surface emits five values and the buyer surface emits six, with
  # no name in common. Without a single vocabulary every integrator invents their
  # own mapping, and the interesting cases are exactly where they get it wrong.
  module Status
    WAITING        = 'waiting'
    PARTIALLY_PAID = 'partially_paid'
    FINISHED       = 'finished'
    EXPIRED        = 'expired'
    FAILED         = 'failed'

    ALL = [WAITING, PARTIALLY_PAID, FINISHED, EXPIRED, FAILED].freeze

    BUYER = {
      'pending' => WAITING,
      'partial' => PARTIALLY_PAID,
      'paid' => FINISHED,
      'overpaid' => FINISHED,
      'expired' => EXPIRED,
      'cancelled' => FAILED
    }.freeze

    TERMINAL = [FINISHED, EXPIRED, FAILED].freeze

    module_function

    # Map `payment_status` from the merchant surface.
    #
    # `unconfirmed` does not exist — older docs listed it. `overpaid` arrives as
    # finished and `cancelled` as failed.
    def from_merchant(value)
      return value if ALL.include?(value)

      raise UnknownStatusError.new(surface: 'merchant', value: value)
    end

    # Map `status` from the buyer surface (GET /v1/invoices/{id}/status).
    def from_buyer(value)
      mapped = BUYER[value]
      raise UnknownStatusError.new(surface: 'buyer', value: value) if mapped.nil?

      mapped
    end

    # No further transitions happen from here.
    def terminal?(value)
      TERMINAL.include?(value)
    end

    # The invoice was paid in full. Safe to fulfil.
    def paid?(value)
      value == FINISHED
    end
  end
end
