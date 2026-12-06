# frozen_string_literal: true

require 'pathname'
Puppet::Type.newtype(:dehydrated_fingerprint) do
  desc 'Stores the SHA256 fingerprint of the public key that belongs to a private key in a JSON file.'

  ensurable

  newparam(:path, namevar: true) do
    desc 'The absolute path of the fingerprint file.'
    validate do |value|
      path = Pathname.new(value)
      raise Puppet::Error, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:private_key) do
    desc 'The absolute path of the private key.'
    validate do |value|
      path = Pathname.new(value)
      raise Puppet::Error, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:password) do
    desc 'The optional password of the private key.'
  end

  autorequire(:dehydrated_key) do
    self[:private_key]
  end
end
