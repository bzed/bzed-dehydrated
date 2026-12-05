# frozen_string_literal: true

# based on https://github.com/camptocamp/puppet-openssl/blob/master/lib/puppet/provider/ssl_pkey/openssl.rb
# Apache License, Version 2.0, January 2004

require 'pathname'
require 'openssl'

Puppet::Type.type(:dehydrated_key).provide(:openssl) do
  desc 'Manages private keys for dehydrated with OpenSSL'

  def self.dirname(resource)
    resource[:path].dirname
  end

  # Returns a reason string if the key does not satisfy the key policy
  # (RSA >= 3072 bits or EC on secp384r1; P-256 is not accepted anymore),
  # nil otherwise.
  def self.weak_key_reason(key)
    min_rsa_bits = 3072
    allowed_ec_curves = %w[secp384r1]
    case key
    when OpenSSL::PKey::RSA
      bits = key.n.num_bits
      "RSA key with #{bits} bits (< #{min_rsa_bits})" if bits < min_rsa_bits
    when OpenSSL::PKey::EC
      curve = key.group.curve_name
      "EC key using curve #{curve}" unless allowed_ec_curves.include?(curve)
    else
      "unsupported key type #{key.class}"
    end
  end

  # Algorithm used to replace a weak key: EC keys always stay EC (P-384),
  # we never rotate them to RSA just because rsa is the default algorithm.
  # Other keys use the configured algorithm.
  def self.rotation_algorithm(resource, old_key)
    old_key.is_a?(OpenSSL::PKey::EC) ? :secp384r1 : resource[:algorithm]
  end

  def self.describe_algorithm(resource, algorithm)
    (algorithm == :rsa) ? "rsa #{resource[:size]}" : algorithm.to_s
  end

  def self.generate_key(resource, algorithm = resource[:algorithm])
    case algorithm
    when :rsa
      OpenSSL::PKey::RSA.new(resource[:size])
    when :secp384r1
      OpenSSL::PKey::EC.generate(algorithm.to_s)
    else
      raise Puppet::Error, "Don't know how to handle #{algorithm} keys."
    end
  end

  def self.to_pem(resource, key)
    if resource[:password]
      cipher = OpenSSL::Cipher.new('aes256')
      key.to_pem(cipher, resource[:password])
    else
      key.to_pem
    end
  end

  def exists?
    return false unless Pathname.new(resource[:path]).exist?

    key = File.read(resource[:path])
    return false if key.empty?
    return false if key.include?('ENCRYPTED') && !resource[:password]

    begin
      key = OpenSSL::PKey.read(key, resource[:password])
    rescue OpenSSL::PKey::PKeyError # wrong password or buggy key
      return false
    end
    return false unless key

    reason = self.class.weak_key_reason(key)
    if reason
      @rotation_algorithm = self.class.rotation_algorithm(resource, key)
      Puppet.warning(
        "#{resource[:path]}: existing #{reason} is not accepted anymore, " \
        "rotating the key to #{self.class.describe_algorithm(resource, @rotation_algorithm)}. " \
        'Services will use the new key once the new certificate has been issued.',
      )
      return false
    end

    true
  end

  def create
    key = self.class.generate_key(resource, @rotation_algorithm || resource[:algorithm])
    pem = self.class.to_pem(resource, key)
    File.write(resource[:path], pem)
  end

  def destroy
    Pathname.new(resource[:path]).delete
  end
end
