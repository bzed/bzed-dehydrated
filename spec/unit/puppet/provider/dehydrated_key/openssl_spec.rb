# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'tmpdir'

describe Puppet::Type.type(:dehydrated_key).provider(:openssl) do
  let(:tmpdir) { Dir.mktmpdir('dehydrated_key_spec') }
  let(:key_path) { File.join(tmpdir, 'test.key') }
  let(:next_path) { "#{key_path}.next" }
  let(:crt_path) { File.join(tmpdir, 'test.crt') }
  let(:algorithm) { :rsa }
  let(:password) { nil }
  let(:resource) do
    params = { path: key_path, algorithm: algorithm, size: 3072, certificate: crt_path }
    params[:password] = password if password
    Puppet::Type.type(:dehydrated_key).new(params)
  end
  let(:provider) { described_class.new(resource) }

  before { allow(Puppet).to receive(:warning) }

  after { FileUtils.rm_rf(tmpdir) }

  # what puppet does for ensure => present
  def apply
    provider.create unless provider.exists?
  end

  def read_key(path)
    OpenSSL::PKey.read(File.read(path), password)
  end

  def write_certificate_for(key)
    crt = OpenSSL::X509::Certificate.new
    crt.version = 2
    crt.serial = 1
    crt.subject = crt.issuer = OpenSSL::X509::Name.parse('/CN=test.example.com')
    crt.public_key = key.is_a?(OpenSSL::PKey::EC) ? OpenSSL::PKey.read(key.public_to_der) : key.public_key
    crt.not_before = Time.now
    crt.not_after = Time.now + 3600
    crt.sign(key, OpenSSL::Digest.new('SHA256'))
    File.write(crt_path, crt.to_pem)
  end

  def mode(path)
    File.stat(path).mode & 0o777
  end

  describe '.weak_key_reason' do
    it 'rejects RSA 2048' do
      expect(described_class.weak_key_reason(OpenSSL::PKey::RSA.new(2048))).to match(%r{2048 bits})
    end

    it 'accepts RSA 3072' do
      expect(described_class.weak_key_reason(OpenSSL::PKey::RSA.new(3072))).to be_nil
    end

    it 'rejects P-256' do
      expect(described_class.weak_key_reason(OpenSSL::PKey::EC.generate('prime256v1'))).to match(%r{prime256v1})
    end

    it 'accepts P-384' do
      expect(described_class.weak_key_reason(OpenSSL::PKey::EC.generate('secp384r1'))).to be_nil
    end
  end

  describe 'without a key' do
    it 'creates the key with the configured algorithm and mode 0600' do
      apply
      expect(read_key(key_path)).to be_a(OpenSSL::PKey::RSA)
      expect(mode(key_path)).to eq(0o600)
      expect(File).not_to exist(next_path)
    end

    context 'with secp384r1 configured' do
      let(:algorithm) { :secp384r1 }

      it 'creates a P-384 key' do
        apply
        expect(read_key(key_path).group.curve_name).to eq('secp384r1')
      end
    end
  end

  describe 'with a compliant key' do
    it 'does nothing' do
      File.write(key_path, OpenSSL::PKey::RSA.new(3072).to_pem)
      expect(provider.exists?).to be true
    end
  end

  describe 'staged rotation of a weak key' do
    let(:old_key) { OpenSSL::PKey::RSA.new(2048) }
    let!(:old_pem) do
      pem = password ? old_key.to_pem(OpenSSL::Cipher.new('aes256'), password) : old_key.to_pem
      File.write(key_path, pem)
      pem
    end

    it 'keeps the current key and stages a new rsa 3072 key with mode 0600' do
      apply
      expect(File.read(key_path)).to eq(old_pem)
      expect(read_key(next_path).n.num_bits).to eq(3072)
      expect(mode(next_path)).to eq(0o600)
      expect(Puppet).to have_received(:warning).with(%r{RSA key with 2048 bits .* staging a new rsa 3072 key in #{Regexp.escape(next_path)}})
    end

    it 'keeps the staged key while waiting for the certificate' do
      apply
      staged_pem = File.read(next_path)
      expect(provider.exists?).to be true
      expect(File.read(next_path)).to eq(staged_pem)
    end

    it 'does not promote while the certificate belongs to the current key' do
      write_certificate_for(old_key)
      apply
      expect(provider.exists?).to be true
      expect(File.read(key_path)).to eq(old_pem)
      expect(File).to exist(next_path)
    end

    it 'promotes the staged key once the certificate matches it' do
      apply
      staged_pem = File.read(next_path)
      write_certificate_for(read_key(next_path))
      expect(provider.exists?).to be false
      provider.create
      expect(File.read(key_path)).to eq(staged_pem)
      expect(File).not_to exist(next_path)
      expect(provider.exists?).to be true
    end

    it 'replaces an unreadable staged key' do
      File.write(next_path, 'garbage')
      apply
      expect(read_key(next_path).n.num_bits).to eq(3072)
    end

    context 'when the weak key is an EC key and rsa is configured (the default)' do
      let(:old_key) { OpenSSL::PKey::EC.generate('prime256v1') }

      it 'never stages an RSA key, but a P-384 key' do
        apply
        expect(read_key(next_path).group.curve_name).to eq('secp384r1')
        expect(Puppet).to have_received(:warning).with(%r{prime256v1 .* staging a new secp384r1 key})
      end
    end

    context 'with secp384r1 configured' do
      let(:algorithm) { :secp384r1 }

      it 'stages a P-384 key for a weak RSA key' do
        apply
        expect(read_key(next_path).group.curve_name).to eq('secp384r1')
      end
    end

    context 'with a key password' do
      let(:password) { 'secret' }

      it 'encrypts the staged key and promotes it' do
        apply
        expect(File.read(next_path)).to include('ENCRYPTED')
        write_certificate_for(read_key(next_path))
        apply
        expect(read_key(key_path).n.num_bits).to eq(3072)
        expect(File).not_to exist(next_path)
      end
    end
  end

  describe 'ensure => absent' do
    it 'removes the key and a staged key' do
      File.write(key_path, 'key')
      File.write(next_path, 'next')
      provider.destroy
      expect(File).not_to exist(key_path)
      expect(File).not_to exist(next_path)
    end
  end

  describe 'type validation' do
    it 'rejects prime256v1' do
      expect { Puppet::Type.type(:dehydrated_key).new(path: key_path, algorithm: :prime256v1) }.to raise_error(Puppet::ResourceError)
    end

    it 'rejects RSA key sizes below 3072' do
      expect { Puppet::Type.type(:dehydrated_key).new(path: key_path, size: 2048) }.to raise_error(Puppet::ResourceError, %r{3072})
    end

    it 'rejects relative certificate paths' do
      expect { Puppet::Type.type(:dehydrated_key).new(path: key_path, certificate: 'test.crt') }.to raise_error(Puppet::ResourceError, %r{absolute})
    end
  end
end
