# frozen_string_literal: true

require 'json'
require 'bigdecimal'

module Payzum
  # JSON handling that does not silently round money.
  #
  # The payments surface returns monetary fields as JSON numbers, frozen for
  # NowPayments compatibility. Ruby's JSON.parse turns those into Float, and
  # 0.123456789012345678 becomes 0.12345678901234568 with no error. So every
  # number literal is quoted before parsing, exactly as the PHP and Go SDKs do,
  # and numbers arrive as exact decimal strings.
  module Json
    DECIMAL_LITERAL = /\A-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?\z/

    module_function

    # Decode JSON with every number preserved as its exact decimal string.
    #
    # Worth being honest about the ceiling: the gateway itself casts these values
    # to double before serialising, so digits may already be lost upstream. What
    # this buys is that the SDK adds no further loss and hands back exactly what
    # the server sent.
    def decode_lossless(json)
      decoded = JSON.parse(quote_numbers(json))
      raise ValidationError.new(nil, 'malformed JSON in API response: expected an object') unless decoded.is_a?(Hash)

      decoded
    rescue JSON::ParserError => e
      raise ValidationError.new(nil, "malformed JSON in API response: #{e.message[0, 120]}")
    end

    # Encode a payload, emitting the named fields as JSON numbers without ever
    # turning them into a Float.
    #
    # The API types price_amount as a JSON number, so it cannot be sent as a
    # string — but casting "0.123456789012345678" to Float to satisfy that
    # produces 0.12345678901234568 on the wire.
    def encode_with_exact_numbers(payload, numeric_fields)
      payload.each do |key, value|
        if value.is_a?(Hash) || value.is_a?(Array)
          raise ValidationError.new(nil, "field #{key.inspect} is a container; exact-number encoding needs a flat payload")
        end
      end

      text = JSON.generate(payload)

      numeric_fields.each do |field|
        next unless payload.key?(field.to_s) || payload.key?(field.to_sym)

        literal = payload[field.to_s] || payload[field.to_sym]
        next unless literal.is_a?(String)

        raise ValidationError.new(field.to_s, "#{literal.inspect} is not a plain decimal number") unless decimal?(literal)

        key = JSON.generate(field.to_s)
        quoted = JSON.generate(literal)
        text = text.sub("#{key}:#{quoted}", "#{key}:#{literal}")
      end

      text
    end

    # A plain JSON number literal: no sign prefix other than '-', no whitespace,
    # no underscores, no hex floats, no leading zeros.
    def decimal?(value)
      DECIMAL_LITERAL.match?(value)
    end

    # A decimal literal greater than zero, decided on the mantissa so "0e10" is
    # not mistaken for a positive amount.
    def positive_decimal?(value)
      return false unless decimal?(value)
      return false if value.start_with?('-')

      mantissa = value.split(/[eE]/, 2).first
      mantissa.match?(/[1-9]/)
    end

    # Wrap every JSON number literal in quotes, leaving string contents alone.
    #
    # Single pass, two states: inside a string or outside it. Inside, the only
    # thing that matters is honouring backslash escapes so an escaped quote does
    # not look like the end of the string.
    def quote_numbers(json)
      out = +''
      in_string = false
      index = 0
      length = json.length

      while index < length
        char = json[index]

        if in_string
          out << char
          if char == '\\' && index + 1 < length
            out << json[index + 1]
            index += 2
            next
          end
          in_string = false if char == '"'
          index += 1
          next
        end

        if char == '"'
          in_string = true
          out << char
          index += 1
          next
        end

        if char == '-' || char.between?('0', '9')
          stop = end_of_number(json, index, length)
          out << '"' << json[index...stop] << '"'
          index = stop
          next
        end

        out << char
        index += 1
      end

      out
    end

    def end_of_number(json, start, length)
      index = start
      index += 1 if index < length && json[index] == '-'
      index = skip_digits(json, index, length)

      if index < length && json[index] == '.'
        index = skip_digits(json, index + 1, length)
      end

      if index < length && %w[e E].include?(json[index])
        index += 1
        index += 1 if index < length && ['+', '-'].include?(json[index])
        index = skip_digits(json, index, length)
      end

      index
    end

    def skip_digits(json, index, length)
      index += 1 while index < length && json[index] >= '0' && json[index] <= '9'
      index
    end
  end
end
