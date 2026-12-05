#!/usr/bin/env ruby

require 'json'
require 'logger'
require 'open3'
require 'uri'
require 'openssl'
require 'net/http'
require 'shellwords'
require 'fileutils'

# journald priority prefixes, keyed by the severity label the Logger formatter
# receives. Every line of a message needs its own prefix, otherwise systemd
# stores continuation lines with the default (info) priority.
JOURNALD_PRIORITIES = {
  'DEBUG' => 7,
  'INFO' => 6,
  'WARN' => 4,
  'ERROR' => 3,
}.freeze

LOG_LEVELS = {
  'debug' => Logger::DEBUG,
  'info' => Logger::INFO,
  'warn' => Logger::WARN,
  'warning' => Logger::WARN,
  'error' => Logger::ERROR,
}.freeze

module RunnerLog
  class << self
    attr_accessor :logger
  end
end

def parse_log_level(value)
  LOG_LEVELS[value.to_s.downcase]
end

def build_logger(io = $stdout, level: Logger::INFO, journald: ENV.key?('JOURNAL_STREAM'))
  # Unbuffered output so each line reaches the journal as soon as it is written.
  io.sync = true if io.respond_to?(:sync=)

  logger = Logger.new(io)
  logger.level = level
  logger.formatter = proc do |severity, time, _progname, message|
    text = message.to_s.sub(/\n+\z/, '')
    if journald
      prefix = "<#{JOURNALD_PRIORITIES.fetch(severity, 6)}>"
      "#{prefix}#{text.gsub("\n", "\n#{prefix}")}\n"
    else
      "#{time.strftime('%Y-%m-%d %H:%M:%S')} #{severity} #{text}\n"
    end
  end
  logger
end

def log
  RunnerLog.logger ||= build_logger
end

# Removes --debug from argv (it wins over the environment) and installs the
# logger. An unusable DEHYDRATED_LOG_LEVEL falls back to info with a warning.
def configure_logging(argv, env = ENV)
  debug = !argv.delete('--debug').nil?
  configured = env['DEHYDRATED_LOG_LEVEL']
  level = parse_log_level(configured)
  RunnerLog.logger = build_logger(level: debug ? Logger::DEBUG : (level || Logger::INFO))

  warning = "invalid DEHYDRATED_LOG_LEVEL #{configured.inspect}, using info"
  log.warn(warning) if !debug && !configured.nil? && level.nil?

  RunnerLog.logger
end

def run_domain_validation_hook(hook, dn, subject_alternative_names = [])
  if hook && File.exist?(hook) && File.executable?(hook)
    domains = [dn] + subject_alternative_names
    # The hook script is responsible for its own argument parsing.
    # Pass domains as separate arguments for robustness.
    cmd = [hook, *domains]
    log.debug("Running domain validation hook: #{cmd.join(' ')}")

    stdout, stderr, status = Open3.capture3(*cmd)
    status = status.to_i >> 8
  else
    stdout = stderr = 'domain validation hook not found or not executable'
    status = 255
  end
  log.debug("Hook stdout: #{stdout}")
  log.debug("Hook stderr: #{stderr}")
  log.debug("Hook status: #{status}")
  [stdout, stderr, status]
end

def run_dehydrated(dehydrated_config, command)
  raise 'dehydrated script not found or missing in config' unless DEHYDRATED && File.exist?(DEHYDRATED) && File.executable?(DEHYDRATED)

  # Construct the command as an array of arguments for Open3.capture3.
  # This avoids shell interpretation and is more robust.
  # Shellwords.split is used for the 'command' string to correctly parse
  # arguments that might contain spaces or quotes (e.g., "--signcsr 'path with spaces'").
  cmd_parts = [DEHYDRATED, '--config', dehydrated_config]
  cmd_parts.concat(Shellwords.split(command))

  log.debug("Running dehydrated: #{cmd_parts.join(' ')}")
  stdout, stderr, status = Open3.capture3(*cmd_parts)
  status_code = status.to_i >> 8
  log.debug("Dehydrated stdout: #{stdout}")
  log.debug("Dehydrated stderr: #{stderr}")
  log.debug("Dehydrated status: #{status_code}")

  [stdout, stderr, status.to_i >> 8]
end

def _get_authority_url(crt, url_description)
  authority_info_access = crt.extensions.find do |extension|
    extension.oid == 'authorityInfoAccess' # 1.3.6.1.5.5.7.1.1
  end
  return nil unless authority_info_access

  descriptions = authority_info_access.value.split "\n"
  url_description = descriptions.find do |description|
    description.start_with? url_description
  end
  return nil unless url_description

  URI url_description[%r{URI:(.*)}, 1]
end

def register_account(dehydrated_config)
  run_dehydrated(dehydrated_config, '--accept-terms --register')
end

def sign_csr(dehydrated_config, csr_file, crt_file, ca_file)
  # tidy url files, not used anymore
  ca_url_file = "#{ca_file}.url"
  FileUtils.rm_f(ca_url_file)

  stdout, stderr, status = run_dehydrated(dehydrated_config, "--signcsr '#{csr_file}'")
  if status.zero?
    # Split the output by the standard PEM certificate delimiters
    certs = stdout.scan(%r{-----BEGIN CERTIFICATE-----(?:.|\n)+?-----END CERTIFICATE-----})
    if certs.size < 2
      stdout = "# -- CA certificate missing? -- \n #{stdout}"
      status = 255
    else
      crt_pem = certs[0]
      ca_chain_pem = "#{certs[1..].join("\n")}\n"
      begin
        # Validate that the strings are valid certificates before writing to disk
        OpenSSL::X509::Certificate.new(crt_pem)
        File.write(crt_file, crt_pem)
        File.write(ca_file, ca_chain_pem)
      rescue OpenSSL::X509::CertificateError => e
        stdout = "# -- is this a certificate?? -- \n #{stdout} \n #{e.message}"
        status = 255
      end
    end
  end
  [stdout, stderr, status]
end

def cert_still_valid?(crt_file, days_valid = 30)
  return unless File.exist?(crt_file)

  raw_crt = File.read(crt_file)
  begin
    crt = OpenSSL::X509::Certificate.new(raw_crt)
    min_valid = Time.now + (days_valid * 24 * 60 * 60)
    crt.not_after > min_valid
  rescue OpenSSL::X509::CertificateError
    false
  end
end

# Key policy: RSA keys need at least 3072 bits, EC keys must not use P-256.
# Chrome will stop trusting P-256 CA keys and recommends moving server keys
# away from P-256 as well.
MIN_RSA_BITS = 3072
ALLOWED_EC_CURVES = %w[secp384r1].freeze

# Returns nil if the CSR is acceptable, an error message otherwise.
def csr_policy_violation(csr_content)
  return 'CSR is empty' if csr_content.nil? || csr_content.strip.empty?

  begin
    request = OpenSSL::X509::Request.new(csr_content)
  rescue OpenSSL::X509::RequestError => e
    return "CSR could not be parsed: #{e.message}"
  end

  key = request.public_key
  return 'CSR signature does not verify' unless request.verify(key)

  case key
  when OpenSSL::PKey::RSA
    bits = key.n.num_bits
    "RSA key with #{bits} bits is not accepted (minimum: #{MIN_RSA_BITS})" if bits < MIN_RSA_BITS
  when OpenSSL::PKey::EC
    curve = key.group.curve_name
    "EC key using curve #{curve} is not accepted (allowed: #{ALLOWED_EC_CURVES.join(', ')})" unless ALLOWED_EC_CURVES.include?(curve)
  else
    "Key type #{key.class} is not accepted"
  end
rescue OpenSSL::PKey::PKeyError => e
  "CSR public key could not be read: #{e.message}"
end

def update_csr(csr_content, csr_file, crt_file, ca_file)
  # only update csr if we have new content
  needs_update = false
  if File.exist?(csr_file)
    old_csr_content = File.read(csr_file)
    needs_update = true if old_csr_content != csr_content
  else
    needs_update = true
  end
  if needs_update
    FileUtils.rm_f(ca_file)
    FileUtils.rm_f(crt_file)

    File.write(csr_file, csr_content)
  end

  needs_update
end

# Run the block with the given variables set in ENV and restore the
# previous environment afterwards, also on early returns or exceptions,
# so variables (e.g. DNS API credentials) never leak into other requests.
def with_environment(env)
  env ||= {}
  saved_env = env.keys.to_h { |key| [key, ENV.fetch(key, nil)] }
  log.debug("Setting environment variables: #{env.keys.inspect}")
  env.each { |key, value| ENV[key] = value.nil? ? nil : value.to_s }
  yield
ensure
  saved_env&.each { |key, value| ENV[key] = value }
end

def handle_request(fqdn, dn, config)
  log.debug("Handling request for fqdn: #{fqdn}, dn: #{dn}")

  # set paths/filenames
  dehydrated_config = config['dehydrated_config']
  letsencrypt_ca_hash = config['letsencrypt_ca_hash']
  request_fqdn_dir = config['request_fqdn_dir']
  request_base_dir = config['request_base_dir']
  base_filename = config['base_filename']
  dn_config_file = File.join(request_base_dir, "#{base_filename}.json")
  crt_file = File.join(request_base_dir, "#{base_filename}.crt")
  csr_content = config['csr_content']
  csr_file = File.join(request_base_dir, "#{base_filename}.csr")
  ca_file = File.join(request_base_dir, "#{base_filename}_ca.pem")
  subject_alternative_names = config['subject_alternative_names'].sort.uniq
  dehydrated_domain_validation_hook_script = config['dehydrated_domain_validation_hook_script']
  dehydrated_hook_script = config['dehydrated_hook_script']

  log.debug("Using dehydrated config: #{dehydrated_config}")
  new_dn_config = {
    'letsencrypt_ca_hash' => letsencrypt_ca_hash,
    'dn' => dn,
    'subject_alternative_names' => subject_alternative_names,
  }
  # read old dn config if it exists
  current_dn_config = if File.exist?(dn_config_file)
                        JSON.parse(File.read(dn_config_file))
                      else
                        new_dn_config
                      end

  log.debug("Current DN config: #{current_dn_config.inspect}")
  # clean up OCSP files as they are not supported by letsencrypt anymore.
  ocsp_file = "#{crt_file}.ocsp"
  FileUtils.rm_f(ocsp_file)

  # register / update account
  # prior to 2024-04, the config did not contain the request_account_dir.  Fall back to the
  # previous method if we don't have request_account_dir in the config (yet?).
  accounts_dir = config['request_account_dir'] || File.join(request_fqdn_dir, 'accounts')
  account_json = File.join(accounts_dir, letsencrypt_ca_hash, 'registration_info.json')
  needs_registration = true
  if File.exist?(account_json)
    begin
      registration_info = JSON.parse(File.read(account_json))
      needs_registration = false if registration_info['status'] == 'valid'
    rescue JSON::ParserError
      needs_registration = true
    end
  end
  if needs_registration
    log.debug("Account registration needed for CA hash #{letsencrypt_ca_hash}")
    stdout, stderr, status = register_account(dehydrated_config)
    return ['Account registration failed', stdout, stderr, status] if status.positive?
  end

  # key_fingerprint_sha256 was removed from fact
  current_dn_config.delete('key_fingerprint_sha256')

  # use >= to allow to add new things to the config hash
  force_update = !(if Gem::Version.new(RUBY_VERSION) > Gem::Version.new('2.3')
                     new_dn_config >= current_dn_config
                   else
                     current_dn_config.reduce(true) do |uptodate, n|
                       c = n[0]
                       s = n[1]
                       uptodate && (new_dn_config[c] == s)
                     end
                   end
                  )

  log.debug("Force update due to config change: #{force_update}")

  # refuse CSRs with weak keys before touching anything on disk.
  policy_violation = csr_policy_violation(csr_content)
  if policy_violation
    log.debug("CSR rejected: #{policy_violation}")
    return ['CSR rejected by key policy', '', policy_violation, 255]
  end

  # update csr and force to
  force_update ||= update_csr(csr_content, csr_file, crt_file, ca_file)

  if !cert_still_valid?(crt_file) || force_update || !cert_still_valid?(ca_file)
    log.debug("Certificate requires update. cert_still_valid?(crt_file): #{cert_still_valid?(crt_file)}, force_update: #{force_update}, cert_still_valid?(ca_file): #{cert_still_valid?(ca_file)}")
    if dehydrated_domain_validation_hook_script && !dehydrated_domain_validation_hook_script.empty?
      stdout, stderr, status = run_domain_validation_hook(
        dehydrated_domain_validation_hook_script,
        dn,
        subject_alternative_names
      )
      return ['Domain validation hook failed', stdout, stderr, status] if status.positive?
    end

    if !(dehydrated_hook_script.nil? || dehydrated_hook_script.empty?) && !(File.exist?(dehydrated_hook_script) && File.executable?(dehydrated_hook_script))
      return ['Configured Dehydrated hook does not exist or is not executable',
              dehydrated_hook_script,
              '',
              255]
    end
    # nothing else to do here, the hook is configured
    # in the dehydrated config file already.

    stdout, stderr, status = sign_csr(dehydrated_config, csr_file, crt_file, ca_file)
    return ['CSR signing failed', stdout, stderr, status] if status.positive? || !File.exist?(crt_file)
  end

  # track currently used config
  File.write(dn_config_file, JSON.generate(new_dn_config))

  [
    'CRT/CA uptodate',
    "(#{dn} for #{fqdn})",
    '',
    0,
  ]
end

def prepare_files(request_config)
  request_base_dir = request_config['request_base_dir']
  dehydrated_config = request_config['dehydrated_config']
  dehydrated_config_content = request_config['dehydrated_config_content']

  log.debug("Preparing files in #{request_base_dir}")
  FileUtils.mkdir_p request_base_dir
  File.write(dehydrated_config, dehydrated_config_content)
end

def run_config(dehydrated_requests_config)
  requests_status = {}
  dehydrated_requests_config.each do |fqdn, dns|
    requests_status[fqdn] = {}
    dns.each do |dn, config|
      prepare_files(config) if config.key?('dehydrated_config_content')
      error_message, stdout, stderr, statuscode = with_environment(config['dehydrated_environment']) do
        handle_request(fqdn, dn, config)
      end
      requests_status[fqdn][dn] = {
        'error_message' => error_message,
        'stdout' => stdout,
        'stderr' => stderr,
        'statuscode' => statuscode,
      }
    end
  end
  requests_status
end

def write_status_file(requests_status, status_file, monitoring_status_file)
  File.write(status_file, JSON.pretty_generate(requests_status))

  errormsg = []
  ok_count = 0
  bad_count = 0
  requests_status.each do |fqdn, dns|
    dns.each do |dn, status|
      if status['statuscode'].to_i.positive?
        bad_count += 1
        errormsg << "#{dn} (from #{fqdn}): #{status['error_message']}"
      else
        ok_count += 1
      end
    end
  end

  monitoring_status = if bad_count.positive?
                        'CRITICAL'
                      else
                        'OK'
                      end
  output = [monitoring_status.to_s, "dehydrated certificates: OK: #{ok_count}, FAILED: #{bad_count}"]
  output += errormsg

  File.write(monitoring_status_file, output.join("\n"))
end

if __FILE__ == $PROGRAM_NAME
  configure_logging(ARGV)

  raise ArgumentError, 'Need to specify config.json as argument' if ARGV.empty?

  log.debug("Starting dehydrated job runner. ARGV: #{ARGV.inspect}")

  dehydrated_host_config_file = ARGV[0]
  dehydrated_host_config = JSON.parse(File.read(dehydrated_host_config_file))
  dehydrated_requests_config_file = dehydrated_host_config['dehydrated_requests_config']
  dehydrated_requests_config = JSON.parse(File.read(dehydrated_requests_config_file))
  # dehydrated_base_dir = dehydrated_host_config['dehydrated_base_dir']
  dehydrated_git_dir = dehydrated_host_config['dehydrated_git_dir']
  dehydrated_status_file = dehydrated_host_config['dehydrated_status_file']
  dehydrated_monitoring_status_file = dehydrated_host_config['dehydrated_monitoring_status_file']
  DEHYDRATED = File.join(dehydrated_git_dir, 'dehydrated')
  log.debug("DEHYDRATED script path: #{DEHYDRATED}")

  request_status = run_config(dehydrated_requests_config)
  write_status_file(
    request_status,
    dehydrated_status_file,
    dehydrated_monitoring_status_file
  )
  log.debug('Dehydrated job runner finished.')
end

# rubocop:disable all
#{
#  "fuzz.foobar.com": {
#    "s.foobar.com": {
#      "subject_alternative_names": [
#
#      ],
#      "base_filename": "s.foobar.com",
#      "crt_serial": "265388138389643886446771048440882966446123",
#      "request_fqdn_dir": "/opt/dehydrated/requests/fuzz.foobar.com",
#      "request_base_dir": "/opt/dehydrated/requests/fuzz.foobar.com/s.foobar.com",
#      "dehydrated_environment": {
#      },
#      "dehydrated_hook_script": "dns-01.sh",
#      "dehydrated_domain_validation_hook_script": null,
#      "letsencrypt_ca_url": "https://acme-staging-v02.api.letsencrypt.org/directory",
#      "letsencrypt_ca_hash": "aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg",
#      "dehydrrated_config": "/opt/dehydrated/requests/fuzz.foobar.com/s.foobar.com/s.foobar.com.config"
#    },
#    "tt.foobar.com": {
#      "subject_alternative_names": [
#
#      ],
#      "base_filename": "tt.foobar.com",
#      "crt_serial": "",
#      "request_fqdn_dir": "/opt/dehydrated/requests/fuzz.foobar.com",
#      "request_base_dir": "/opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com",
#      "dehydrated_environment": {
#      },
#      "dehydrated_hook_script": "dns-01.sh",
#      "dehydrated_domain_validation_hook_script": null,
#      "letsencrypt_ca_url": "https://acme-staging-v02.api.letsencrypt.org/directory",
#      "letsencrypt_ca_hash": "aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg",
#      "dehydrrated_config": "/opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config"
#    }
#  }
#}
#
#{"base_dir":"/etc/dehydrated","crt_dir":"/etc/dehydrated/certs","csr_dir":"/etc/dehydrated/csr","dehydrated_base_dir":"/opt/dehydrated","dehydrated_host":"fuzz.foobar.com","dehydrated_puppetmaster":"puppet.foobar.com","dehydrated_requests_dir":"/opt/dehydrated/requests","dehydrated_requests_config":"/opt/dehydrated/requests.json","key_dir":"/etc/dehydrated/private"}


# dehydrated@fuzz:~/dehydrated$ ./dehydrated  --config /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config --accept-terms --register
# # INFO: Using main config file /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config
# + Generating account key...
# + Registering account key with ACME server...
# + Done!
# dehydrated@fuzz:~/dehydrated$ ./dehydrated  --config /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config --account
# # INFO: Using main config file /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config
# + Updating registration id: 7051511 contact information...
# + Backup /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info.json as /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info-1538498361.json
# + Populate /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info.json
# + Done!
# dehydrated@fuzz:~/dehydrated$ cat /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info.json
# {
#   "id": 7051511,
#   "key": {
#     "kty": "RSA",
#     "n": "zNF9NidRA9VLRfUtDFcK4xnFOXmR-rWA-O76XHGlbDLcBJYkA513GTVcnfZ1la_nK4qIrkH2WDIFX0wMyym9o_YTqbSa966vhhQM4d-S9qMP1aoInbEqLvePi5t-ZbxfPG6PsrgEcDirtP_BvmYhhCF0Q871cqaG2h8ZCkfl7MIRJGOVKpM8_AwcP7VBdoXRF-twNBzKdwRksGODmKJ-69KLZ6X-l1XUwN77p_1-YpJdsodNlwGrm_4NpJP_hySnTq3bunhZZYLwBogcswKEgj2m2-fYuhRWeGv4cLmRyPC8huF5nJUwsUyTB2bCqyIJJzpnWn3O-d8818Q64377Bk4hMhc9xHC4xSRTxFbNYK0aLlBz6-SMLcxXpbyzl7zsoWN12kdSt9ZIN-dPNH01KucE3Y0xzUm7D8Fxu6NfizQEDQq7a4er0WQnxfuVFYauwpVzreO_g3Ba-KKpcz32rWD9Bk68TQPuOJdlLlUev6EVsTueL3Ywbkm66p3QsrAdcsfFKDtzjYLl-D2PYNrxgNLravZxN0Q4I03NRuZeEeMx7t77TTcATmLsDazLYdOeWKyYnL0D6N-POg17t2S0ms76RVokiyPjbWXa7LJgmXK46EnqVvFE5yOhJQLnoJrRv3TQAoFUYiTtlAtI7oodzNqQf_bVAVf7FZa1ZjRYuss",
#     "e": "AQAB"
#   },
#   "initialIp": "2a02:16a8:dc4:a01::211",
#   "createdAt": "2018-10-02T16:39:08Z",
#   "status": "valid"
# }dehydrated@fuzz:~/dehydrated$
# dehydrated@fuzz:~/dehydrated$ vim /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config
# dehydrated@fuzz:~/dehydrated$ ./dehydrated  --config /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config --account
# # INFO: Using main config file /opt/dehydrated/requests/fuzz.foobar.com/tt.foobar.com/tt.foobar.com.config
# + Updating registration id: 7051511 contact information...
# + Backup /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info.json as /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info-1538498472.json
# + Populate /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info.json
# + Done!
# dehydrated@fuzz:~/dehydrated$ cat /opt/dehydrated/requests/fuzz.foobar.com/accounts/aHR0cHM6Ly9hY21lLXN0YWdpbmctdjAyLmFwaS5sZXRzZW5jcnlwdC5vcmcvZGlyZWN0b3J5Cg/registration_info.json
# {
#   "id": 7051511,
#   "key": {
#     "kty": "RSA",
#     "n": "zNF9NidRA9VLRfUtDFcK4xnFOXmR-rWA-O76XHGlbDLcBJYkA513GTVcnfZ1la_nK4qIrkH2WDIFX0wMyym9o_YTqbSa966vhhQM4d-S9qMP1aoInbEqLvePi5t-ZbxfPG6PsrgEcDirtP_BvmYhhCF0Q871cqaG2h8ZCkfl7MIRJGOVKpM8_AwcP7VBdoXRF-twNBzKdwRksGODmKJ-69KLZ6X-l1XUwN77p_1-YpJdsodNlwGrm_4NpJP_hySnTq3bunhZZYLwBogcswKEgj2m2-fYuhRWeGv4cLmRyPC8huF5nJUwsUyTB2bCqyIJJzpnWn3O-d8818Q64377Bk4hMhc9xHC4xSRTxFbNYK0aLlBz6-SMLcxXpbyzl7zsoWN12kdSt9ZIN-dPNH01KucE3Y0xzUm7D8Fxu6NfizQEDQq7a4er0WQnxfuVFYauwpVzreO_g3Ba-KKpcz32rWD9Bk68TQPuOJdlLlUev6EVsTueL3Ywbkm66p3QsrAdcsfFKDtzjYLl-D2PYNrxgNLravZxN0Q4I03NRuZeEeMx7t77TTcATmLsDazLYdOeWKyYnL0D6N-POg17t2S0ms76RVokiyPjbWXa7LJgmXK46EnqVvFE5yOhJQLnoJrRv3TQAoFUYiTtlAtI7oodzNqQf_bVAVf7FZa1ZjRYuss",
#     "e": "AQAB"
#   },
#   "initialIp": "2a02:16a8:dc4:a01::211",
#   "createdAt": "2018-10-02T16:39:08Z",
#   "status": "valid"
# }dehydrated@fuzz:~/dehydrated$
#
