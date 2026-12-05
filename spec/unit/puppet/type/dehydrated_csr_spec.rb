# frozen_string_literal: true

require 'spec_helper'

describe Puppet::Type.type(:dehydrated_csr) do
  let(:base) { { path: '/tmp/test.csr', common_name: 'test.example.com' } }

  it 'defaults to SHA512' do
    expect(described_class.new(base)[:digest]).to eq('SHA512')
  end

  %w[SHA256 SHA-384 SHA512].each do |digest|
    it "accepts #{digest}" do
      expect(described_class.new(base.merge(digest: digest))[:digest]).to eq(digest)
    end
  end

  %w[MD5 SHA1 SHA SHA224].each do |digest|
    it "rejects #{digest}" do
      expect { described_class.new(base.merge(digest: digest)) }.to raise_error(Puppet::ResourceError, %r{Unsupported digest})
    end
  end
end
