# frozen_string_literal: true

# based on https://github.com/camptocamp/puppet-openssl/blob/master/lib/puppet/provider/ssl_pkey/openssl.rb
# Apache License, Version 2.0, January 2004

require 'pathname'
require 'openssl'
require 'fileutils'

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

  # Path of the staged replacement for a weak key. The CSR is generated
  # from it, and it replaces the current key once the certificate issued
  # for it has been deployed, so the key in use always matches the
  # deployed certificate.
  def self.next_path(path)
    "#{path}.next"
  end

  # Returns the key at path, or nil if it is missing, empty or unreadable.
  def self.read_key(path, password)
    return nil unless File.exist?(path)

    content = File.read(path)
    return nil if content.empty?
    return nil if content.include?('ENCRYPTED') && !password

    OpenSSL::PKey.read(content, password)
  rescue OpenSSL::PKey::PKeyError # wrong password or broken key
    nil
  end

  def self.certificate_matches?(certificate_path, key)
    return false unless certificate_path && File.exist?(certificate_path)

    OpenSSL::X509::Certificate.new(File.read(certificate_path)).check_private_key(key)
  rescue OpenSSL::X509::CertificateError
    false
  end

  # Write the key readable for the owner only, File[$key] fixes owner/mode.
  def self.write_key(path, pem)
    File.open(path, File::WRONLY | File::CREAT | File::TRUNC, 0o600) { |f| f.write(pem) }
    File.chmod(0o600, path)
  end

  def next_path
    self.class.next_path(resource[:path])
  end

  def exists?
    @action = nil
    staged = self.class.read_key(next_path, resource[:password])

    if staged && self.class.certificate_matches?(resource[:certificate], staged)
      @action = :promote
      return false
    end

    key = self.class.read_key(resource[:path], resource[:password])
    unless key
      @action = :create
      return false
    end

    reason = self.class.weak_key_reason(key)
    return true unless reason
    # waiting for the certificate of the staged key
    return true if staged && !self.class.weak_key_reason(staged)

    @action = :stage
    @rotation_algorithm = self.class.rotation_algorithm(resource, key)
    Puppet.warning(
      "#{resource[:path]}: existing #{reason} is not accepted anymore, " \
      "staging a new #{self.class.describe_algorithm(resource, @rotation_algorithm)} key in #{next_path}. " \
      'It replaces the current key together with the certificate issued for it.',
    )
    false
  end

  def create
    case @action
    when :promote
      File.rename(next_path, resource[:path])
      Puppet.notice("#{resource[:path]}: replaced by the staged key, its certificate has been deployed")
    when :stage
      key = self.class.generate_key(resource, @rotation_algorithm)
      self.class.write_key(next_path, self.class.to_pem(resource, key))
    else
      key = self.class.generate_key(resource)
      self.class.write_key(resource[:path], self.class.to_pem(resource, key))
    end
  end

  def destroy
    [resource[:path], next_path].each { |path| FileUtils.rm_f(path) }
  end
end
