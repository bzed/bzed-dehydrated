# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'tmpdir'

describe Puppet::Type.type(:dehydrated_csr).provider(:openssl) do
  let(:tmpdir) { Dir.mktmpdir('dehydrated_csr_spec') }
  let(:key_path) { File.join(tmpdir, 'test.key') }
  let(:csr_path) { File.join(tmpdir, 'test.csr') }
  let(:resource) do
    Puppet::Type.type(:dehydrated_csr).new(
      path: csr_path, private_key: key_path, common_name: 'test.example.com', force: true,
    )
  end
  let(:provider) { described_class.new(resource) }

  after { FileUtils.rm_rf(tmpdir) }

  def write_key(key)
    File.write(key_path, key.to_pem)
  end

  context 'when the CSR matches the key' do
    it 'exists' do
      write_key(OpenSSL::PKey::RSA.new(3072))
      provider.create
      expect(provider.exists?).to be true
    end
  end

  context 'with a staged replacement key (<key>.next)' do
    let(:next_key) { OpenSSL::PKey::EC.generate('secp384r1') }

    before do
      write_key(OpenSSL::PKey::RSA.new(2048))
      provider.create
      File.write("#{key_path}.next", next_key.to_pem)
    end

    it 'does not accept a CSR of the current key' do
      expect(provider.exists?).to be false
    end

    it 'creates the CSR from the staged key' do
      provider.create
      request = OpenSSL::X509::Request.new(File.read(csr_path))
      expect(request.verify(next_key)).to be true
      expect(provider.exists?).to be true
    end
  end

  # After a key rotation the key type can change (e.g. P-256 -> RSA), and
  # OpenSSL raises "wrong public key type" when verifying the old CSR.
  {
    'EC CSR, RSA key' => [-> { OpenSSL::PKey::EC.generate('prime256v1') }, -> { OpenSSL::PKey::RSA.new(3072) }],
    'RSA CSR, EC key' => [-> { OpenSSL::PKey::RSA.new(2048) }, -> { OpenSSL::PKey::EC.generate('secp384r1') }],
    'P-256 CSR, P-384 key' => [-> { OpenSSL::PKey::EC.generate('prime256v1') }, -> { OpenSSL::PKey::EC.generate('secp384r1') }],
  }.each do |description, (old_key, new_key)|
    context "with #{description}" do
      before do
        write_key(old_key.call)
        provider.create
        write_key(new_key.call)
      end

      it 'does not exist, so the CSR gets regenerated' do
        expect(provider.exists?).to be false
      end

      it 'creates a CSR matching the new key' do
        provider.create
        request = OpenSSL::X509::Request.new(File.read(csr_path))
        expect(request.verify(OpenSSL::PKey.read(File.read(key_path)))).to be true
      end
    end
  end
end
