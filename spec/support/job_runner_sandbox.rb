# frozen_string_literal: true

require 'json'
require 'open3'
require 'openssl'
require 'rbconfig'
require 'tmpdir'
require 'fileutils'

# Black box sandbox for files/dehydrated_job_runner.rb.
#
# Builds a throwaway directory tree holding a fake `dehydrated` client, the
# requests.json layout manifests/setup/requests.pp produces and the host.json
# the runner expects, then executes the real runner script as a subprocess.
# Only the observable outside of the runner is asserted: the calls it makes
# into dehydrated, the files it writes and the status files it produces.
class JobRunnerSandbox
  CA_HASH = 'test-ca-hash'
  RUNNER = File.expand_path('../../files/dehydrated_job_runner.rb', __dir__)

  attr_reader :root

  def initialize
    @root = Dir.mktmpdir('dehydrated-job-runner')
    @requests = {}
    FileUtils.mkdir_p([requests_dir, git_dir])
    fake_dehydrated
    write_host_config
  end

  # Appends one request exactly as manifests/setup/requests.pp would produce
  # it and returns the request_base_dir.
  def add_request(fqdn:, domain:, csr_pem:, sans: [domain], env: {}, validation_hook: nil, hook: nil)
    request_fqdn_dir = File.join(requests_dir, fqdn)
    request_base_dir = File.join(request_fqdn_dir, domain)

    @requests[[fqdn, domain]] = {
      'subject_alternative_names' => sans,
      'base_filename' => domain,
      'crt_serial' => '',
      'request_fqdn_dir' => request_fqdn_dir,
      'request_base_dir' => request_base_dir,
      'request_account_dir' => File.join(request_fqdn_dir, 'accounts'),
      'dehydrated_environment' => env,
      'dehydrated_hook_script' => hook,
      'dehydrated_domain_validation_hook_script' => validation_hook,
      'letsencrypt_ca_url' => 'https://acme.example.com/directory',
      'letsencrypt_ca_hash' => CA_HASH,
      'dehydrated_config' => File.join(request_base_dir, "#{domain}.config"),
      'dehydrated_config_content' => "# fake dehydrated config\n",
      'csr_file' => File.join(request_base_dir, "#{domain}.csr"),
      'csr_content' => csr_pem,
    }

    write_requests_config
    write_registration(fqdn) if @registration
    request_base_dir
  end

  def csr(key = OpenSSL::PKey::RSA.new(3072), common_name: 'test.example.com')
    request = OpenSSL::X509::Request.new
    request.subject = OpenSSL::X509::Name.parse("/CN=#{common_name}")
    request.public_key = key.is_a?(OpenSSL::PKey::EC) ? OpenSSL::PKey.read(key.public_to_der) : key.public_key
    request.sign(key, OpenSSL::Digest.new('SHA256'))
    request.to_pem
  end

  # Lays out the files a previous run would have left behind.
  def write_existing(domain:, csr_pem:, crt_days_left:, ca_days_left: crt_days_left, config: nil)
    base = request_base_dir_for(domain)
    FileUtils.mkdir_p(base)

    File.write(File.join(base, "#{domain}.csr"), csr_pem)
    File.write(File.join(base, "#{domain}.crt"), certificate(common_name: domain, days_left: crt_days_left))
    File.write(File.join(base, "#{domain}_ca.pem"),
               "#{certificate(common_name: "#{domain} CA", days_left: ca_days_left)}\n")
    File.write(File.join(base, "#{domain}.json"), JSON.generate(config || expected_dn_config(domain)))
    base
  end

  # A valid account registration keeps the runner from calling --register.
  def register_account(valid: true)
    @registration = valid ? 'valid' : 'deactivated'
    @requests.each_key { |fqdn, _dn| write_registration(fqdn) }
    self
  end

  def fake_dehydrated(sign_certs: 2, register_exit: 0, sign_exit: 0)
    File.write(dehydrated_script, <<~RUBY)
      #!#{ENV.fetch('JOB_RUNNER_RUBY', RbConfig.ruby)}
      require 'openssl'

      CALLS = #{calls_file.inspect}
      SIGNED_CSR = #{signed_csr_file.inspect}
      SIGN_CERTS = #{sign_certs}
      REGISTER_EXIT = #{register_exit}
      SIGN_EXIT = #{sign_exit}

      File.open(CALLS, 'a') { |log| log.puts(ARGV.join(' ')) }

      exit REGISTER_EXIT if ARGV.include?('--register')

      if ARGV.include?('--signcsr')
        File.write(SIGNED_CSR, File.read(ARGV[ARGV.index('--signcsr') + 1]))
        exit SIGN_EXIT unless SIGN_EXIT.zero?

        key = OpenSSL::PKey::EC.generate('secp384r1')
        public_key = OpenSSL::PKey.read(key.public_to_der)
        SIGN_CERTS.times do |index|
          cert = OpenSSL::X509::Certificate.new
          cert.version = 2
          cert.serial = index + 1
          cert.subject = OpenSSL::X509::Name.parse("/CN=fake-\#{index}.example.com")
          cert.issuer = cert.subject
          cert.public_key = public_key
          cert.not_before = Time.now - 60
          cert.not_after = Time.now + (90 * 24 * 60 * 60)
          factory = OpenSSL::X509::ExtensionFactory.new
          factory.subject_certificate = cert
          factory.issuer_certificate = cert
          cert.add_extension(factory.create_extension('basicConstraints', 'CA:TRUE', true))
          cert.sign(key, OpenSSL::Digest.new('SHA256'))
          puts cert.to_pem
        end
      end

      exit 0
    RUBY
    File.chmod(0o755, dehydrated_script)
    self
  end

  def run(*args, env: {})
    Open3.capture3({ 'JOURNAL_STREAM' => nil }.merge(env), interpreter, RUNNER, *args, host_config_file)
  end

  def calls
    return [] unless File.exist?(calls_file)

    File.readlines(calls_file, chomp: true)
  end

  # content of the CSR file the last --signcsr call was given
  def signed_csr
    File.read(signed_csr_file) if File.exist?(signed_csr_file)
  end

  def status
    JSON.parse(File.read(status_file))
  end

  def monitoring
    File.read(monitoring_file)
  end

  def file(domain, suffix)
    path = File.join(request_base_dir_for(domain), "#{domain}#{suffix}")
    File.exist?(path) ? File.read(path) : nil
  end

  def cleanup
    FileUtils.remove_entry(root) if File.directory?(root)
  end

  private

  def interpreter
    ENV.fetch('JOB_RUNNER_RUBY', RbConfig.ruby)
  end

  def certificate(common_name:, days_left:)
    key = OpenSSL::PKey::EC.generate('secp384r1')
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = OpenSSL::X509::Name.parse("/CN=#{common_name}")
    cert.issuer = cert.subject
    cert.public_key = OpenSSL::PKey.read(key.public_to_der)
    cert.not_before = Time.now - 60
    cert.not_after = Time.now + (days_left * 24 * 60 * 60)

    factory = OpenSSL::X509::ExtensionFactory.new
    factory.subject_certificate = cert
    factory.issuer_certificate = cert
    cert.add_extension(factory.create_extension('basicConstraints', 'CA:TRUE', true))
    cert.sign(key, OpenSSL::Digest.new('SHA256'))
    cert.to_pem
  end

  def expected_dn_config(domain)
    entry = request_entry(domain)
    {
      'letsencrypt_ca_hash' => CA_HASH,
      'dn' => domain,
      'subject_alternative_names' => entry['subject_alternative_names'].sort.uniq,
    }
  end

  def request_entry(domain)
    @requests.values.find do |entry|
      entry['base_filename'] == domain
    end || raise(ArgumentError, "no request added for #{domain}")
  end

  def request_base_dir_for(domain)
    request_entry(domain)['request_base_dir']
  end

  def write_requests_config
    config = {}
    @requests.each do |(fqdn, dn), entry|
      config[fqdn] ||= {}
      config[fqdn][dn] = entry
    end
    File.write(requests_config_file, JSON.pretty_generate(config))
  end

  def write_registration(fqdn)
    dir = File.join(requests_dir, fqdn, 'accounts', CA_HASH)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, 'registration_info.json'), JSON.generate('status' => @registration))
  end

  def write_host_config
    File.write(host_config_file, JSON.pretty_generate(
                                   'dehydrated_requests_config' => requests_config_file,
                                   'dehydrated_git_dir' => git_dir,
                                   'dehydrated_status_file' => status_file,
                                   'dehydrated_monitoring_status_file' => monitoring_file,
                                 ))
  end

  def git_dir
    File.join(root, 'git')
  end

  def dehydrated_script
    File.join(git_dir, 'dehydrated')
  end

  def requests_dir
    File.join(root, 'requests')
  end

  def requests_config_file
    File.join(root, 'requests.json')
  end

  def host_config_file
    File.join(root, 'host.json')
  end

  def status_file
    File.join(root, 'status.json')
  end

  def monitoring_file
    File.join(root, 'monitoring.txt')
  end

  def calls_file
    File.join(root, 'calls.log')
  end

  def signed_csr_file
    File.join(root, 'signed.csr')
  end
end
