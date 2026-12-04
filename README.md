# payzum — official Ruby SDK

Non-custodial crypto and stablecoin payments for Ruby applications. The SDK
owns the four things that break payment integrations: webhook signature
verification, exact decimal amounts, the retry policy, and the status
vocabulary.

**Docs** · https://merchant.payzum.com/docs  
**Site** · https://payzum.com  
**Agent index** · https://merchant.payzum.com/llms.txt

```ruby
# Gemfile
gem 'payzum'
```

Requires Ruby 3.0 or newer. **Zero runtime dependencies** — stdlib only.

## Charge a customer

```ruby
payzum = Payzum::Payzum.new(ENV.fetch('PAYZUM_API_KEY'))

invoice = payzum.payments.create(
  price_amount: '49.99',   # String: nothing is rounded on the way in
  price_currency: 'usd',
  pay_currency: 'all',     # the buyer picks the coin on the hosted checkout
  order_id: 'ORDER-12345',
  ipn_callback_url: 'https://shop.example/webhooks/payzum',
  success_url: 'https://shop.example/thanks',
  cancel_url: 'https://shop.example/cart',
  idempotency_key: 'ORDER-12345'
)

redirect_to invoice['invoice_url']
```

Always send an `idempotency_key`: without one the SDK refuses to retry a create,
because a blind retry can mint a second real invoice and charge twice.

A 201 with no `invoice_url` raises `Payzum::Resources::Payments::MissingInvoiceURL`
— the draft exists, so read it by `payment_id`.

## Get notified when it's paid

```ruby
MAX_WEBHOOK_BYTES = 1 << 20

post '/webhooks/payzum' do
  request.body.rewind
  raw = request.body.read(MAX_WEBHOOK_BYTES)   # the RAW bytes; never re-serialise

  verifier = payzum.webhooks(ENV.fetch('PAYZUM_WEBHOOK_SECRET'))

  begin
    payload = verifier.verify_payment_ipn(raw, request.env)
  rescue Payzum::SignatureError => e
    halt(e.reason == Payzum::SignatureError::MALFORMED_PAYLOAD ? 400 : 401)
  end

  # Deduplicate on the id INSIDE the signed body, never on a header: the header
  # is not covered by the HMAC.
  event_id = verifier.event_id_from_payload(payload)
  halt(200) if seen?(event_id)

  status = Payzum::Status.from_merchant(payload['payment_status'])
  fulfil!(payload['order_id']) if Payzum::Status.paid?(status)

  200
end
```

The order is fulfilled **from the signed notification, never from the buyer's
return**. A closed tab must not lose a paid order.

## Statuses

| Merchant (`payment_status`) | Buyer (`status`) |
|---|---|
| `waiting` | `pending` |
| `partially_paid` | `partial` |
| `finished` | `paid`, **`overpaid`** |
| `expired` | `expired` |
| `failed` | `cancelled` |

`Status.from_merchant` and `Status.from_buyer` raise `UnknownStatusError` for
anything else instead of guessing — a new value from the API must never be
treated as paid.

Five IPN event types exist, two of them security-relevant:
`wrong_token_received` and `suspicious_token_received`.

## Errors

Branch on the code, never on the message.

```ruby
begin
  payzum.payments.get('pzi_…')
rescue Payzum::APIError => e
  case e.code
  when Payzum::ErrorCode::PAYMENT_NOT_FOUND then render_404
  when Payzum::ErrorCode::QUOTA_EXCEEDED     then render_busy   # a 429, and not retryable
  else raise if e.retryable?
  end
rescue Payzum::TransportError => e
  # No HTTP response at all. The server's state is unknown: a create is not
  # retried after one unless it carried an Idempotency-Key.
end
```

Exactly three of the sixteen codes are retryable, and `QUOTA_EXCEEDED` — which
arrives as a 429 — is deliberately not one of them: too many invoices are open,
so retrying makes it worse.

## Amounts are exact

Every monetary field decodes to its exact source text, never a Float:

```ruby
invoice = payzum.payments.get('pzi_…')
invoice['pay_amount'] # => "0.123456789012345678"
```

Outbound, `price_amount` reaches the API as a JSON **number** with every digit
you supplied. The validator uses the same grammar, so `NaN`, `Inf`, `1_000` and
hex floats are rejected before anything is sent.

The buyer surface is the exact source for a settled amount:

```ruby
status = payzum.invoices.status('pzi_…')
status.pay_amount        # "49.99"
status.amount_received   # "49.99"
```

The ceiling worth knowing: the gateway itself casts to double before
serialising, so the merchant surface may already have lost digits upstream.

## Testing your integration

- `Payzum::Payzum.sandbox(key)` points at `https://staging.payzum.com`, which
  has isolated data and **separate API keys**.
- Unit tests: inject a transport (`transport:`) and a `sleeper:` lambda so
  backoff is asserted instead of slept.
- `HTTPTransport.new(ca_file:)` trusts a custom CA bundle — a corporate proxy or
  a test harness. Verification is never disabled.
- Contract tests: `payzum-dev/payzum-conformance` runs this SDK against a real
  HTTPS fake API and compares it with the other languages.

MIT licensed. See `llms.txt` for the one-page summary agents read first.
