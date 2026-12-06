# frozen_string_literal: true

require 'pathname'
require 'openssl'
Puppet::Type.type(:dehydrated_pfx).provide(:openssl) do
  desc 'Manages PKCS12 (pfx) files with OpenSSL.'

  commands openssl: 'openssl'

  def self.certificate(filename, read_array)
    file = File.read(filename)
    if read_array
      file.split('-----BEGIN ').grep(%r{^CERTIFICATE.*}).map do |cert|
        OpenSSL::X509::Certificate.new("-----BEGIN #{cert}")
      end
    else
      OpenSSL::X509::Certificate.new(file)
    end
  end

  def self.private_key(resource)
    key = File.read(resource[:private_key])
    begin
      OpenSSL::PKey.read(key, resource[:key_password])
    rescue OpenSSL::PKey::PKeyError
      false
    end
  end

  def exists?
    if File.exist?(resource[:path])
      begin
        # Read in binary mode because Ruby on Windows needs it.
        pfx_data = File.binread(resource[:path])
        pfx = OpenSSL::PKCS12.new(pfx_data, resource[:key_password])
        ca = self.class.certificate(resource[:ca], true)
        cert = self.class.certificate(resource[:certificate], false)
        key = self.class.private_key(resource)
        return false unless key

        pfx_ca_serials = pfx.ca_certs.map { |pfx_cert| pfx_cert.serial.to_s }.sort
        ca_serials = ca.map { |pfx_cert| pfx_cert.serial.to_s }.sort
        pfx_ca_serials == ca_serials &&
          pfx.certificate.serial.to_s == cert.serial.to_s &&
          key.to_pem == pfx.key.to_pem
      rescue OpenSSL::PKCS12::PKCS12Error, OpenSSL::X509::CertificateError, OpenSSL::PKey::PKeyError
        false
      end
    else
      false
    end
  end

  def create
    ca = self.class.certificate(resource[:ca], true)
    cert = self.class.certificate(resource[:certificate], false)
    key = self.class.private_key(resource)

    return false unless key

    unless cert.check_private_key(key)
      # This occurs after a key rotation, until the new certificate is issued.
      Puppet.warning("#{resource[:path]}: certificate does not match private key (yet), not building pfx file.")
      return false
    end

    begin
      # The `macalg` parameter is not available in the OpenSSL Ruby version that
      # ships with Puppet. Use the command line tool instead.
      if resource[:mac_algorithm] && (Gem::Version.new(RUBY_VERSION) < Gem::Version.new('3.3.0'))
        cmd = [
          'pkcs12', '-export',
          '-in', resource[:certificate],
          '-inkey', resource[:private_key],
          '-out', resource[:path],
          '-certfile', resource[:ca],
          '-name', resource[:pkcs12_name],
          '-macalg', resource[:mac_algorithm],
        ]
        cmd.push('-certpbe', resource[:certpbe]) if resource[:certpbe]
        cmd.push('-keypbe', resource[:keypbe]) if resource[:keypbe]
        if resource[:password]
          cmd.push('-passout', "pass:#{resource[:password]}")
        else
          cmd.push('-passout', 'pass:')
        end
        cmd.push('-passin', "pass:#{resource[:key_password]}") if resource[:key_password]
        openssl(cmd)
      else
        # Use the native Ruby method when no specific MAC algorithm is required,
        # or with Ruby 3.3.0 or later.
        keypbe = resource[:keypbe]
        certpbe = resource[:certpbe]
        if keypbe == 'NONE' && certpbe == 'NONE'
          keypbe = nil
          certpbe = nil
        end

        pfx = OpenSSL::PKCS12.create(
          resource[:password],
          resource[:pkcs12_name],
          key,
          cert,
          ca,
          keypbe,
          certpbe,
        )

        # Only available with Ruby 3.3.0 or later.
        pfx.set_mac(nil, nil, nil, resource[:mac_algorithm]) if resource[:mac_algorithm]

        # Write in binary mode because Windows needs it.
        File.binwrite(resource[:path], pfx.to_der)
      end
    rescue OpenSSL::PKCS12::PKCS12Error, Puppet::ExecutionFailure => e
      FileUtils.rm_f(resource[:path])
      raise Puppet::Error, "Failed to create pfx file: #{e.message}"
    rescue StandardError => e
      raise Puppet::Error, "Unknown error while creating pfx file: #{e.class} - #{e.message}"
    end
  end

  def destroy
    Pathname.new(resource[:path]).delete
  end
end
