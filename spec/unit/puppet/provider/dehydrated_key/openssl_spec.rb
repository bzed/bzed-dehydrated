# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'tmpdir'

describe Puppet::Type.type(:dehydrated_key).provider(:openssl) do
  let(:tmpdir) { Dir.mktmpdir('dehydrated_key_spec') }
  let(:key_path) { File.join(tmpdir, 'test.key') }
  let(:resource) do
    Puppet::Type.type(:dehydrated_key).new(path: key_path, algorithm: algorithm, size: 3072)
  end
  let(:provider) { described_class.new(resource) }
  let(:algorithm) { :rsa }

  after { FileUtils.rm_rf(tmpdir) }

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

  describe '#exists?' do
    it 'is false without a key file' do
      expect(provider.exists?).to be false
    end

    it 'is true for a compliant key' do
      File.write(key_path, OpenSSL::PKey::RSA.new(3072).to_pem)
      expect(provider.exists?).to be true
    end

    it 'is false and warns for a weak RSA key, so it gets rotated' do
      File.write(key_path, OpenSSL::PKey::RSA.new(2048).to_pem)
      allow(Puppet).to receive(:warning)
      expect(provider.exists?).to be false
      expect(Puppet).to have_received(:warning).with(%r{rotating the key})
    end

    context 'with secp384r1 configured' do
      let(:algorithm) { :secp384r1 }

      it 'is false and warns for an existing P-256 key, so it gets rotated' do
        File.write(key_path, OpenSSL::PKey::EC.generate('prime256v1').to_pem)
        allow(Puppet).to receive(:warning)
        expect(provider.exists?).to be false
        expect(Puppet).to have_received(:warning).with(%r{prime256v1})
      end

      it 'creates a P-384 key' do
        provider.create
        key = OpenSSL::PKey.read(File.read(key_path))
        expect(key.group.curve_name).to eq('secp384r1')
      end
    end
  end

  describe 'rotation target' do
    before { allow(Puppet).to receive(:warning) }

    def rotate(old_key)
      File.write(key_path, old_key.to_pem)
      expect(provider.exists?).to be false
      provider.create
      OpenSSL::PKey.read(File.read(key_path))
    end

    context 'with rsa configured (the default)' do
      it 'never rotates a weak EC key to RSA, but to P-384' do
        key = rotate(OpenSSL::PKey::EC.generate('prime256v1'))
        expect(key).to be_a(OpenSSL::PKey::EC)
        expect(key.group.curve_name).to eq('secp384r1')
        expect(Puppet).to have_received(:warning).with(%r{prime256v1 .* rotating the key to secp384r1})
      end

      it 'rotates a weak RSA key to RSA with the configured size' do
        key = rotate(OpenSSL::PKey::RSA.new(2048))
        expect(key).to be_a(OpenSSL::PKey::RSA)
        expect(key.n.num_bits).to eq(3072)
        expect(Puppet).to have_received(:warning).with(%r{rotating the key to rsa 3072})
      end
    end

    context 'with secp384r1 configured' do
      let(:algorithm) { :secp384r1 }

      it 'rotates a weak RSA key to P-384' do
        key = rotate(OpenSSL::PKey::RSA.new(2048))
        expect(key.group.curve_name).to eq('secp384r1')
      end
    end

    it 'creates new keys with the configured algorithm' do
      provider.create
      expect(OpenSSL::PKey.read(File.read(key_path))).to be_a(OpenSSL::PKey::RSA)
    end
  end

  describe 'type validation' do
    it 'rejects prime256v1' do
      expect { Puppet::Type.type(:dehydrated_key).new(path: key_path, algorithm: :prime256v1) }.to raise_error(Puppet::ResourceError)
    end

    it 'rejects RSA key sizes below 3072' do
      expect { Puppet::Type.type(:dehydrated_key).new(path: key_path, size: 2048) }.to raise_error(Puppet::ResourceError, %r{3072})
    end
  end
end
