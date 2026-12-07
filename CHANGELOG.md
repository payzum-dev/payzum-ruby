# Changelog

All notable changes to the Payzum Ruby SDK are documented here.
This project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.1.1] — 2026-12-07

### Changed
- The README links the documentation, the site and the agent index
  (`llms.txt`), so the RubyGems page carries them. Nothing in the library
  changed.

## [0.1.0] — 2026-12-02

### Added
- `Payzum::Payzum` client with production and staging environments, an
  injectable transport and sleeper, and a per-request timeout.
- `payments` (`create`, `get`, `list`), `invoices.status`, `currencies`
  (`list`, `find`, `on_chain`, cached), `rates` (`estimate`, `min_amount`) and
  `health`.
- `Payzum::Verifier` for the three signature families, with the shared vector
  corpus in `testdata/`.
- Exact decimal handling in both directions: no amount passes through a Float.
- Retry policy matching the API: three retryable codes, `Retry-After` honoured
  and clamped, creates never retried without an idempotency key, and a 60-second
  consistency-window floor when one is supplied.
- Conformance runner in `payzum-conformance` covering the same 49 contract
  checks as the PHP and Go SDKs.
