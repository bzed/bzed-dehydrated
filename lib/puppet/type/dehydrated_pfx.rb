# frozen_string_literal: true

require 'pathname'

Puppet::Type.newtype(:dehydrated_pfx) do
  desc 'Manages PKCS12 (pfx) files for dehydrated.'

  ensurable

  newparam(:path, namevar: true) do
    desc 'The absolute path of the pfx file.'
    validate do |value|
      path = Pathname.new(value)
      raise ArgumentError, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:password) do
    desc 'The optional password of the PKCS12 container.'
    defaultto do
      nil
    end
  end

  newparam(:key_password) do
    desc 'The optional password of the private key.'
    defaultto do
      nil
    end
  end

  newparam(:certificate) do
    desc 'The absolute path of the certificate to put into the PKCS12 container.'
    validate do |value|
      path = Pathname.new(value)
      raise Puppet::Error, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:ca) do
    desc 'The absolute path of the CA certificates to put into the PKCS12 container.'
    validate do |value|
      path = Pathname.new(value)
      raise Puppet::Error, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:pkcs12_name) do
    desc 'The friendly name of the key and the PKCS12 container.'
    defaultto do
      path = Pathname.new(@resource[:path])
      path.basename(path.extname).to_s
    end
  end

  newparam(:private_key) do
    desc 'The absolute path of the private key file.'
    defaultto do
      path = Pathname.new(@resource[:path])
      "#{path.dirname}/#{path.basename(path.extname)}.key"
    end
    validate do |value|
      path = Pathname.new(value)
      raise Puppet::Error, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:mac_algorithm) do
    desc 'The MAC algorithm of the PKCS12 container, for example `sha1` or `sha256`.'
    defaultto do
      nil
    end
  end

  newparam(:certpbe) do
    desc 'The certificate encryption algorithm, for example `AES-256-CBC` or `3DES-CBC`.'
    defaultto do
      nil
    end
  end

  newparam(:keypbe) do
    desc 'The private key encryption algorithm, for example `AES-256-CBC` or `3DES-CBC`.'
    defaultto do
      nil
    end
  end

  autorequire(:dehydrated_key) do
    self[:private_key]
  end

  autorequire(:file) do
    self[:private_key]
  end

  def refresh
    provider.create
  end
end
