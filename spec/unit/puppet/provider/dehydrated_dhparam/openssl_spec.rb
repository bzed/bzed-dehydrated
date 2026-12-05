# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'tmpdir'
require 'open3'

describe Puppet::Type.type(:dehydrated_dhparam).provider(:openssl) do
  let(:tmpdir) { Dir.mktmpdir('dehydrated_dhparam_spec') }
  let(:path) { File.join(tmpdir, 'test.dh') }
  let(:provider) { described_class.new(Puppet::Type.type(:dehydrated_dhparam).new(path: path, size: 2048)) }

  after { FileUtils.rm_rf(tmpdir) }

  def write_dh(bits)
    # use the RFC 7919 group for 2048 bits, generating those takes too long.
    cmd = if bits == 2048
            %w[openssl genpkey -genparam -algorithm DH -pkeyopt group:ffdhe2048]
          else
            ['openssl', 'dhparam', bits.to_s]
          end
    out, status = Open3.capture2(*cmd, err: File::NULL)
    raise 'openssl dhparam failed' unless status.success?

    File.write(path, out)
  end

  it 'is false without a file' do
    expect(provider.exists?).to be false
  end

  it 'is true for params of the configured size' do
    write_dh(2048)
    expect(provider.exists?).to be true
  end

  it 'is false for smaller params, so they get regenerated' do
    write_dh(1024)
    expect(provider.exists?).to be false
  end

  it 'rejects sizes below 2048 in the type' do
    expect { Puppet::Type.type(:dehydrated_dhparam).new(path: path, size: 1024) }.to raise_error(Puppet::ResourceError, %r{2048})
  end
end
