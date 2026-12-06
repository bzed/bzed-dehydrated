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

# Tool output is tagged with the locale's encoding. The systemd unit sets no
# locale, so that is US-ASCII while the hook and dehydrated still print UTF-8.
# Invalid bytes raise in every string operation, which would abort the run
# before the status files are written.
def utf8(str)
  str.to_s.dup.force_encoding(Encoding::UTF_8).scrub
end

def build_logger(io = $stdout, level: Logger::INFO, journald: ENV.key?('JOURNAL_STREAM'))
  # Unbuffered output so each line reaches the journal as soon as it is written.
  io.sync = true if io.respond_to?(:sync=)

  logger = Logger.new(io)
  logger.level = level
  logger.formatter = proc do |severity, time, _progname, message|
    text = utf8(message).sub(/\n+\z/, '')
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
  RunnerLog.logger = build_logger(
    level: debug ? Logger::DEBUG : (level || Logger::INFO),
    journald: env.key?('JOURNAL_STREAM'),
  )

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
    stdout = utf8(stdout)
    stderr = utf8(stderr)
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
  stdout = utf8(stdout)
  stderr = utf8(stderr)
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

# Prefix of every per-request log line, so runs with several requests stay
# readable.
def request_tag(fqdn, dn)
  "[#{fqdn}/#{dn}]"
end

# Returns [state, not_after] for the certificate in file: :missing when there
# is no file, :unreadable when it is not a certificate, :expiring when it
# expires within days_valid and :valid otherwise. Only :valid means the
# certificate is still good enough to keep.
def certificate_state(file, days_valid = 30)
  return [:missing, nil] unless File.exist?(file)

  raw_crt = File.read(file)
  begin
    crt = OpenSSL::X509::Certificate.new(raw_crt)
    min_valid = Time.now + (days_valid * 24 * 60 * 60)
    if crt.not_after > min_valid
      [:valid, crt.not_after]
    else
      [:expiring, crt.not_after]
    end
  rescue OpenSSL::X509::CertificateError
    [:unreadable, nil]
  end
end

# Keys of current whose value differs in new, i.e. the config changes that
# make an update necessary. Adding keys is allowed, so only known keys count.
def changed_config_keys(current, new)
  current.keys.reject { |key| new.key?(key) && new[key] == current[key] }.sort
end

# First non-empty line of a tool's output (stderr first): what a one-line
# error message can usefully say about why it failed.
def first_output_line(stdout, stderr)
  [stderr, stdout].each do |output|
    line = utf8(output).lines.map(&:strip).reject(&:empty?).first
    return line if line
  end
  'no output'
end

# Human readable reason why a certificate file needs to be replaced, nil when
# it is still good.
def certificate_reason(label, state, not_after)
  case state
  when :missing
    "#{label} missing"
  when :unreadable
    "#{label} unreadable"
  when :expiring
    days_left = ((not_after - Time.now) / 86_400).floor
    "#{label} expires #{not_after.utc.strftime('%Y-%m-%d')} (in #{days_left} days)"
  end
end

# Human readable reasons why a certificate is requested (or re-signed). An
# empty list means there is nothing to do.
def renewal_reasons(config_keys:, csr_update:, crt_state:, ca_state:)
  reasons = []
  reasons << "configuration changed: #{config_keys.join(', ')}" unless config_keys.empty?
  reasons << 'new CSR' if csr_update == :new
  reasons << 'CSR changed' if csr_update == :changed

  { 'certificate' => crt_state, 'CA chain' => ca_state }.each do |label, (state, not_after)|
    reason = certificate_reason(label, state, not_after)
    reasons << reason if reason
  end
  reasons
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

# Writes the CSR when its content changed, dropping the certificates that no
# longer belong to it. Returns :new when there was no CSR yet, :changed when
# the content differs and nil when the CSR is up to date.
def update_csr(csr_content, csr_file, crt_file, ca_file)
  update = if !File.exist?(csr_file)
             :new
           elsif File.read(csr_file) != csr_content
             :changed
           end
  return nil unless update

  FileUtils.rm_f(ca_file)
  FileUtils.rm_f(crt_file)

  File.write(csr_file, csr_content)
  update
end

def account_registered?(account_json)
  return false unless File.exist?(account_json)

  JSON.parse(File.read(account_json))['status'] == 'valid'
rescue JSON::ParserError
  false
end

# Registers the ACME account when the stored registration is missing or not
# valid. Returns nil on success and the error tuple on failure.
def register_account_if_needed(tag, config, dehydrated_config, letsencrypt_ca_hash)
  # prior to 2024-04, the config did not contain the request_account_dir.  Fall back to the
  # previous method if we don't have request_account_dir in the config (yet?).
  accounts_dir = config['request_account_dir'] || File.join(config['request_fqdn_dir'], 'accounts')
  account_json = File.join(accounts_dir, letsencrypt_ca_hash, 'registration_info.json')
  return nil if account_registered?(account_json)

  log.info("#{tag} registering ACME account")
  stdout, stderr, status = register_account(dehydrated_config)
  return nil unless status.positive?

  log.error("#{tag} account registration failed (exit #{status}): #{first_output_line(stdout, stderr)}")
  ['Account registration failed', stdout, stderr, status]
end

def usable_hook?(hook)
  hook.nil? || hook.empty? || (File.exist?(hook) && File.executable?(hook))
end

# Runs the domain validation hook and checks the dehydrated hook before the
# CSR may be signed. Returns nil when signing may go ahead and the error tuple
# otherwise.
def preparation_failure(tag, config, dn, subject_alternative_names)
  validation_hook = config['dehydrated_domain_validation_hook_script']
  if validation_hook && !validation_hook.empty?
    stdout, stderr, status = run_domain_validation_hook(validation_hook, dn, subject_alternative_names)
    if status.positive?
      log.error("#{tag} domain validation hook failed (exit #{status}): #{first_output_line(stdout, stderr)}")
      return ['Domain validation hook failed', stdout, stderr, status]
    end
  end

  hook = config['dehydrated_hook_script']
  # nothing else to do here, the hook is configured
  # in the dehydrated config file already.
  return nil if usable_hook?(hook)

  log.error("#{tag} dehydrated hook #{hook} does not exist or is not executable")
  ['Configured Dehydrated hook does not exist or is not executable', hook, '', 255]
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

# Handles one request and returns [error_message, stdout, stderr, statuscode].
# run_stats, when given, counts the certificates that were issued during the
# run so run_config can summarise it.
def handle_request(fqdn, dn, config, run_stats = nil)
  tag = request_tag(fqdn, dn)

  # set paths/filenames
  dehydrated_config = config['dehydrated_config']
  letsencrypt_ca_hash = config['letsencrypt_ca_hash']
  request_base_dir = config['request_base_dir']
  base_filename = config['base_filename']
  dn_config_file = File.join(request_base_dir, "#{base_filename}.json")
  crt_file = File.join(request_base_dir, "#{base_filename}.crt")
  csr_content = config['csr_content']
  csr_file = File.join(request_base_dir, "#{base_filename}.csr")
  ca_file = File.join(request_base_dir, "#{base_filename}_ca.pem")
  subject_alternative_names = config['subject_alternative_names'].sort.uniq

  log.debug("#{tag} checking request (base filename #{base_filename})")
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
  registration_failure = register_account_if_needed(tag, config, dehydrated_config, letsencrypt_ca_hash)
  return registration_failure if registration_failure

  # key_fingerprint_sha256 was removed from fact
  current_dn_config.delete('key_fingerprint_sha256')

  # adding keys to the config hash is allowed, changing a known one is not
  config_keys = changed_config_keys(current_dn_config, new_dn_config)
  log.debug("#{tag} configuration keys differing from the stored ones: #{config_keys.inspect}")

  # refuse CSRs with weak keys before touching anything on disk.
  policy_violation = csr_policy_violation(csr_content)
  if policy_violation
    log.error("#{tag} CSR rejected by key policy: #{policy_violation}")
    return ['CSR rejected by key policy', '', policy_violation, 255]
  end

  # a changed configuration already forces a renewal, and it must leave the
  # stored CSR and the certificates alone (the old `force_update ||=` did not
  # reach update_csr in that case).
  csr_update = update_csr(csr_content, csr_file, crt_file, ca_file) if config_keys.empty?
  crt_state = certificate_state(crt_file)
  ca_state = certificate_state(ca_file)
  reasons = renewal_reasons(
    config_keys: config_keys,
    csr_update: csr_update,
    crt_state: crt_state,
    ca_state: ca_state,
  )

  if reasons.empty?
    log.info("#{tag} nothing to do, certificate valid until #{crt_state[1].utc.strftime('%Y-%m-%d')}")
  else
    log.info("#{tag} requesting certificate: #{reasons.join(', ')}")

    failure = preparation_failure(tag, config, dn, subject_alternative_names)
    return failure if failure

    stdout, stderr, status = sign_csr(dehydrated_config, csr_file, crt_file, ca_file)
    if status.positive? || !File.exist?(crt_file)
      log.error("#{tag} signing failed (exit #{status}): #{first_output_line(stdout, stderr)}")
      return ['CSR signing failed', stdout, stderr, status]
    end

    begin
      issued = OpenSSL::X509::Certificate.new(File.read(crt_file))
      log.info(
        "#{tag} certificate issued, serial #{issued.serial.to_s(16)}, " \
        "valid until #{issued.not_after.utc.strftime('%Y-%m-%d')}",
      )
    rescue StandardError
      # reporting must not turn a successful signing into a failed run
      log.info("#{tag} certificate issued")
    end
    run_stats[:issued] += 1 if run_stats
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
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  run_stats = { ok: 0, failed: 0, issued: 0 }
  requests_status = {}
  dehydrated_requests_config.each do |fqdn, dns|
    requests_status[fqdn] = {}
    dns.each do |dn, config|
      requests_status[fqdn][dn] = run_request(fqdn, dn, config, run_stats)
    end
  end

  log_run_summary(started, run_stats)
  requests_status
end

# Runs one request and returns its status.json entry. An unexpected error is
# logged with the request context and then aborts the run, as before.
def run_request(fqdn, dn, config, run_stats)
  prepare_files(config) if config.key?('dehydrated_config_content')
  error_message, stdout, stderr, statuscode = with_environment(config['dehydrated_environment']) do
    handle_request(fqdn, dn, config, run_stats)
  end

  outcome = statuscode.to_i.positive? ? :failed : :ok
  run_stats[outcome] += 1
  {
    'error_message' => error_message,
    'stdout' => stdout,
    'stderr' => stderr,
    'statuscode' => statuscode,
  }
rescue StandardError => e
  log.error("#{request_tag(fqdn, dn)} unexpected error: #{e.class}: #{e.message}")
  raise
end

# One summary line per run, at warning level when something failed.
def log_run_summary(started, run_stats)
  duration = format('%.1f', Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
  summary = "run finished in #{duration}s: #{run_stats[:ok]} ok, " \
            "#{run_stats[:failed]} failed, #{run_stats[:issued]} certificates issued"
  run_stats[:failed].zero? ? log.info(summary) : log.warn(summary)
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

  request_count = dehydrated_requests_config.values.sum(&:size)
  log.info("starting run: #{request_count} requests from #{dehydrated_requests_config_file}")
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
