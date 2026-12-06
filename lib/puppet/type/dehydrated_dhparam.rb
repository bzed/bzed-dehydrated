# frozen_string_literal: true

# idea taken from https://github.com/camptocamp/puppet-openssl/blob/master/lib/puppet/type/dhparam.rb
# Apache License, Version 2.0, January 2004

require 'pathname'
Puppet::Type.newtype(:dehydrated_dhparam) do
  desc 'Manages Diffie-Hellman parameter files for dehydrated.'

  ensurable

  newparam(:path, namevar: true) do
    desc 'The absolute path of the DH parameter file.'
    validate do |value|
      path = Pathname.new(value)
      raise ArgumentError, "Path must be absolute: #{path}" unless path.absolute?
    end
  end

  newparam(:size) do
    desc 'The size of the DH parameters in bits. The minimum is 2048.'
    defaultto 2048
    validate do |value|
      size = value.to_i
      raise Puppet::Error, "Size must be an integer >= 2048: #{value.inspect}" if size < 2048 || value.to_s != size.to_s
    end
    munge(&:to_i)
  end
end
