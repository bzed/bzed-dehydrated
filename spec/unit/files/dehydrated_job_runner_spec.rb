# frozen_string_literal: true

require 'spec_helper'
require 'openssl'

load File.expand_path('../../../files/dehydrated_job_runner.rb', __dir__)

describe 'dehydrated_job_runner' do
  def csr_for(key)
    request = OpenSSL::X509::Request.new
    request.subject = OpenSSL::X509::Name.parse('/CN=test.example.com')
    request.public_key = key.is_a?(OpenSSL::PKey::EC) ? OpenSSL::PKey.read(key.public_to_der) : key.public_key
    request.sign(key, OpenSSL::Digest.new('SHA256'))
    request.to_pem
  end

  describe 'csr_policy_violation' do
    it 'accepts RSA 3072' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::RSA.new(3072)))).to be_nil
    end

    it 'accepts P-384' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::EC.generate('secp384r1')))).to be_nil
    end

    it 'rejects RSA 2048' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::RSA.new(2048)))).to match(%r{2048 bits})
    end

    it 'rejects P-256' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::EC.generate('prime256v1')))).to match(%r{prime256v1})
    end

    it 'rejects garbage' do
      expect(csr_policy_violation('not a csr')).to match(%r{could not be parsed})
    end

    it 'rejects empty CSRs' do
      expect(csr_policy_violation(nil)).to eq('CSR is empty')
    end
  end

  describe 'with_environment' do
    before do
      ENV['DEHYDRATED_SPEC_EXISTING'] = 'old'
      ENV.delete('DEHYDRATED_SPEC_NEW')
    end

    after do
      ENV.delete('DEHYDRATED_SPEC_EXISTING')
      ENV.delete('DEHYDRATED_SPEC_NEW')
    end

    let(:env) { { 'DEHYDRATED_SPEC_EXISTING' => 'new', 'DEHYDRATED_SPEC_NEW' => 'secret' } }

    it 'sets the variables inside the block' do
      inside = with_environment(env) { [ENV.fetch('DEHYDRATED_SPEC_EXISTING', nil), ENV.fetch('DEHYDRATED_SPEC_NEW', nil)] }
      expect(inside).to eq(%w[new secret])
    end

    it 'restores the previous environment afterwards' do
      with_environment(env) { nil }
      expect(ENV.fetch('DEHYDRATED_SPEC_EXISTING', nil)).to eq('old')
      expect(ENV).not_to have_key('DEHYDRATED_SPEC_NEW')
    end

    it 'restores the environment when the block raises' do
      expect { with_environment(env) { raise 'boom' } }.to raise_error(RuntimeError, 'boom')
      expect(ENV).not_to have_key('DEHYDRATED_SPEC_NEW')
    end

    it 'returns the block value' do
      expect(with_environment(nil) { 42 }).to eq(42)
    end
  end
end
