# frozen_string_literal: true

# idea taken from https://github.com/camptocamp/puppet-openssl/blob/master/lib/puppet/provider/dhparam/openssl.rb
# Apache License, Version 2.0, January 2004

require 'pathname'
require 'openssl'
Puppet::Type.type(:dehydrated_dhparam).provide(:openssl) do
  desc 'Manages dhparam files with OpenSSL'

  commands openssl: 'openssl'

  def exists?
    return false unless Pathname.new(resource[:path]).exist?

    content = File.read(resource[:path])
    return false if content.empty?

    begin
      dh = OpenSSL::PKey::DH.new(content)
      # regenerate if the configured size changed, e.g. from 1024 to 2048.
      dh.params_ok? && dh.p.num_bits == resource[:size]
    rescue OpenSSL::PKey::DHError
      false
    end
  end

  def create
    dh = OpenSSL::PKey::DH.new(resource[:size])
    File.write(resource[:path], dh.to_pem)
  end

  def destroy
    Pathname.new(resource[:path]).delete
  end
end
