# frozen_string_literal: true

require_relative 'lib/payzum/version'

Gem::Specification.new do |spec|
  spec.name          = 'payzum'
  spec.version       = Payzum::VERSION
  spec.authors       = ['Payzum']
  spec.email         = ['dev@payzum.com']

  spec.summary       = 'Official Ruby SDK for the Payzum crypto payment API.'
  spec.description   = 'Accept crypto and stablecoins non-custodially with Payzum. ' \
                       'The SDK owns webhook signature verification, exact decimal amounts, ' \
                       'the retry policy and the status vocabulary.'
  spec.homepage      = 'https://payzum.com'
  spec.license       = 'MIT'

  spec.required_ruby_version = '>= 3.0'

  spec.metadata['homepage_uri']        = spec.homepage
  spec.metadata['source_code_uri']     = 'https://github.com/payzum-dev/payzum-ruby'
  spec.metadata['changelog_uri']       = 'https://github.com/payzum-dev/payzum-ruby/blob/main/CHANGELOG.md'
  spec.metadata['bug_tracker_uri']     = 'https://github.com/payzum-dev/payzum-ruby/issues'
  spec.metadata['documentation_uri']   = 'https://merchant.payzum.com/docs'
  spec.metadata['rubygems_mfa_required'] = 'true'

  spec.files = Dir['lib/**/*.rb'] + %w[README.md CHANGELOG.md LICENSE llms.txt]
  spec.require_paths = ['lib']

  spec.add_development_dependency 'rspec', '~> 3.13'
  spec.add_development_dependency 'rubocop', '~> 1.66'
  spec.add_development_dependency 'rubocop-rspec', '~> 3.0'
end
