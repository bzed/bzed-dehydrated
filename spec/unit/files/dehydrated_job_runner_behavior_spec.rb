# frozen_string_literal: true

require 'spec_helper'
require 'json'
require 'openssl'
require_relative '../../support/job_runner_sandbox'

# Pins the current behaviour of files/dehydrated_job_runner.rb. These
# assertions describe what the runner does today and must keep passing while
# the runner is changed.
describe 'dehydrated job runner behavior' do
  let(:fqdn) { 'dehydrated.example.com' }
  let(:dn) { 'test.example.com' }
  let(:sandbox) { JobRunnerSandbox.new }
  let(:csr_pem) { sandbox.csr }
  let(:tag) { "[#{fqdn}/#{dn}]" }
  # The runner logs at info unless told otherwise; JOURNAL_STREAM is stripped
  # by the sandbox so the readable "TIMESTAMP LEVEL message" format is used.
  let(:info_env) { { 'DEHYDRATED_LOG_LEVEL' => 'info' } }
  # The systemd unit sets no locale, so the runner sees a US-ASCII default
  # external encoding while hooks and dehydrated may print UTF-8.
  let(:no_locale_env) { { 'LANG' => nil, 'LC_ALL' => nil, 'LC_CTYPE' => nil } }

  after { sandbox.cleanup }

  def not_after(pem)
    OpenSSL::X509::Certificate.new(pem).not_after.getutc
  end

  def serial(pem)
    OpenSSL::X509::Certificate.new(pem).serial.to_s(16)
  end

  def utc_date(time)
    time.strftime('%Y-%m-%d')
  end

  def registration_call(base, domain)
    "--config #{File.join(base, "#{domain}.config")} --accept-terms --register"
  end

  def sign_call(base, domain)
    "--config #{File.join(base, "#{domain}.config")} --signcsr #{File.join(base, "#{domain}.csr")}"
  end

  def status_for(sandbox, fqdn, domain)
    sandbox.status.fetch(fqdn).fetch(domain)
  end

  it 'signs a new request' do
    base = sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)

    stdout, _stderr, process = sandbox.run(env: info_env)

    expect(process.exitstatus).to eq(0)
    expect(sandbox.calls).to eq([registration_call(base, dn), sign_call(base, dn)])
    expect(stdout).to include("#{tag} registering ACME account")
    expect(stdout).to include("#{tag} requesting certificate: new CSR, certificate missing, CA chain missing")
    expect(stdout).to include(
      "#{tag} certificate issued, serial #{serial(sandbox.file(dn, '.crt'))}, " \
      "valid until #{utc_date(not_after(sandbox.file(dn, '.crt')))}",
    )
    expect(sandbox.file(dn, '.csr')).to eq(csr_pem)
    expect(OpenSSL::X509::Certificate.new(sandbox.file(dn, '.crt'))).to be_a(OpenSSL::X509::Certificate)
    expect(OpenSSL::X509::Certificate.new(sandbox.file(dn, '_ca.pem'))).to be_a(OpenSSL::X509::Certificate)
    expect(JSON.parse(sandbox.file(dn, '.json'))).to eq(
      'letsencrypt_ca_hash' => JobRunnerSandbox::CA_HASH,
      'dn' => dn,
      'subject_alternative_names' => [dn],
    )

    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CRT/CA uptodate')
    expect(status['statuscode']).to eq(0)
    expect(sandbox.monitoring.lines.first.chomp).to eq('OK')
  end

  it 'does nothing for an unchanged valid certificate' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(domain: dn, csr_pem: csr_pem, crt_days_left: 60)
    crt = sandbox.file(dn, '.crt')
    ca = sandbox.file(dn, '_ca.pem')

    stdout, _stderr, process = sandbox.run(env: info_env)

    expect(process.exitstatus).to eq(0)
    expect(sandbox.calls).to eq([])
    expect(stdout).to include("#{tag} nothing to do, certificate valid until #{utc_date(not_after(crt))}")
    expect(sandbox.file(dn, '.crt')).to eq(crt)
    expect(sandbox.file(dn, '_ca.pem')).to eq(ca)

    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CRT/CA uptodate')
    expect(status['statuscode']).to eq(0)
  end

  it 're-signs when the CSR changed' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(domain: dn, csr_pem: sandbox.csr(common_name: 'old.example.com'), crt_days_left: 60)

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(stdout).to include("#{tag} requesting certificate: CSR changed")
    expect(sandbox.file(dn, '.csr')).to eq(csr_pem)
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 're-signs when the certificate expires within 30 days' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(domain: dn, csr_pem: csr_pem, crt_days_left: 10)
    expires_at = not_after(sandbox.file(dn, '.crt'))

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(stdout).to include(
      "#{tag} requesting certificate: certificate expires #{utc_date(expires_at)} (in 9 days)",
    )
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 're-signs when the CA chain expires within 30 days' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(domain: dn, csr_pem: csr_pem, crt_days_left: 60, ca_days_left: 10)
    ca_expires_at = OpenSSL::X509::Certificate.new(sandbox.file(dn, '_ca.pem')).not_after.getutc

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(stdout).to include(
      "#{tag} requesting certificate: CA chain expires #{utc_date(ca_expires_at)} (in 9 days)",
    )
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 're-signs when the SANs changed' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, sans: [dn, "www.#{dn}"])
    sandbox.register_account
    sandbox.write_existing(
      domain: dn,
      csr_pem: csr_pem,
      crt_days_left: 60,
      config: {
        'letsencrypt_ca_hash' => JobRunnerSandbox::CA_HASH,
        'dn' => dn,
        'subject_alternative_names' => [dn],
      },
    )

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(stdout).to include("#{tag} requesting certificate: configuration changed: subject_alternative_names")
    expect(JSON.parse(sandbox.file(dn, '.json'))['subject_alternative_names']).to eq([dn, "www.#{dn}"])
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 'signs the new CSR when the configuration and the CSR changed together' do
    sandbox.fake_dehydrated(sign_exit: 1)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, sans: [dn, "www.#{dn}"])
    sandbox.register_account
    stored_csr = sandbox.csr(common_name: 'stored.example.com')
    base = sandbox.write_existing(
      domain: dn,
      csr_pem: stored_csr,
      crt_days_left: 60,
      config: {
        'letsencrypt_ca_hash' => JobRunnerSandbox::CA_HASH,
        'dn' => dn,
        'subject_alternative_names' => [dn],
      },
    )

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(stdout).to include(
      "#{tag} requesting certificate: configuration changed: subject_alternative_names, CSR changed",
    )
    expect(sandbox.signed_csr).to eq(csr_pem)
    expect(sandbox.file(dn, '.csr')).to eq(csr_pem)
    expect(File.exist?(File.join(base, "#{dn}.crt"))).to be(false)
    expect(File.exist?(File.join(base, "#{dn}_ca.pem"))).to be(false)
    expect(status_for(sandbox, fqdn, dn)['error_message']).to eq('CSR signing failed')
  end

  it 'reports a failed account registration' do
    sandbox.fake_dehydrated(register_exit: 1)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).to be_empty
    expect(stdout).to include("#{tag} registering ACME account")
    expect(stdout).to include("#{tag} account registration failed (exit 1): no output")
    expect(sandbox.file(dn, '.crt')).to be_nil
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Account registration failed')
    expect(status['statuscode']).to eq(1)
    expect(sandbox.monitoring.lines.first.chomp).to eq('CRITICAL')
  end

  it 'rejects weak CSRs without touching files' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: sandbox.csr(OpenSSL::PKey::RSA.new(2048)))
    sandbox.register_account
    stored = sandbox.csr(common_name: 'stored.example.com')
    sandbox.write_existing(domain: dn, csr_pem: stored, crt_days_left: 60)

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls).to eq([])
    expect(stdout).to include(
      "#{tag} CSR rejected by key policy: RSA key with 2048 bits is not accepted (minimum: 3072)",
    )
    expect(sandbox.file(dn, '.csr')).to eq(stored)
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CSR rejected by key policy')
    expect(status['statuscode']).to eq(255)
  end

  it 'passes the dn and all SANs to the domain validation hook' do
    arguments = File.join(sandbox.root, 'hook-arguments.txt')
    hook = File.join(sandbox.root, 'validate.sh')
    File.write(hook, "#!/bin/sh\nfor argument in \"$@\"; do echo \"$argument\" >> '#{arguments}'\ndone\nexit 0\n")
    File.chmod(0o755, hook)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, sans: [dn, "www.#{dn}"], validation_hook: hook)
    sandbox.register_account

    stdout, _stderr, process = sandbox.run(env: info_env)

    expect(process.exitstatus).to eq(0)
    expect(stdout).to include("#{tag} requesting certificate: new CSR, certificate missing, CA chain missing")
    expect(File.readlines(arguments, chomp: true)).to eq([dn, dn, "www.#{dn}"])
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CRT/CA uptodate')
    expect(status['statuscode']).to eq(0)
  end

  it 'reports a failing domain validation hook' do
    hook = File.join(sandbox.root, 'validate.sh')
    File.write(hook, "#!/bin/sh\nprintf 'hook exploded\\n' >&2\nexit 3\n")
    File.chmod(0o755, hook)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, validation_hook: hook)
    sandbox.register_account

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).to be_empty
    expect(stdout).to include("#{tag} domain validation hook failed (exit 3): hook exploded")
    expect(sandbox.file(dn, '.crt')).to be_nil
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Domain validation hook failed')
    expect(status['statuscode']).to eq(3)
  end

  it 'logs non-ASCII hook output without a locale' do
    hook = File.join(sandbox.root, 'validate.sh')
    File.write(hook, "#!/bin/sh\nprintf 'Validierung fehlgeschlagen: ä\\n'\nexit 0\n")
    File.chmod(0o755, hook)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, validation_hook: hook)
    sandbox.register_account

    stdout, _stderr, process = sandbox.run('--debug', env: no_locale_env)

    expect(process.exitstatus).to eq(0)
    expect(stdout.b).to include('Validierung fehlgeschlagen: ä'.b)
    expect(sandbox.status).to be_a(Hash)
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CRT/CA uptodate')
    expect(status['statuscode']).to eq(0)
  end

  it 'reports a failing hook with non-ASCII output without a locale' do
    hook = File.join(sandbox.root, 'validate.sh')
    File.write(hook, "#!/bin/sh\nprintf 'Validierung fehlgeschlagen: ä\\n' >&2\nexit 3\n")
    File.chmod(0o755, hook)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, validation_hook: hook)
    sandbox.register_account

    stdout, _stderr, process = sandbox.run(env: no_locale_env)

    expect(process.exitstatus).to eq(0)
    expect(stdout.b).to include(
      "#{tag} domain validation hook failed (exit 3): Validierung fehlgeschlagen: ä".b,
    )
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Domain validation hook failed')
    expect(status['statuscode']).to eq(3)
    expect(status['stderr'].b).to include('ä'.b)
  end

  it 'reports a missing dehydrated hook' do
    missing_hook = File.join(sandbox.root, 'hooks', 'missing-hook.sh')
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, hook: missing_hook)
    sandbox.register_account

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(sandbox.calls.grep(%r{--signcsr})).to be_empty
    expect(stdout).to include(
      "#{tag} dehydrated hook #{missing_hook} does not exist or is not executable",
    )
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Configured Dehydrated hook does not exist or is not executable')
    expect(status['statuscode']).to eq(255)
  end

  it 'reports missing CA certificates in the dehydrated output' do
    sandbox.fake_dehydrated(sign_certs: 1)
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(stdout).to include("#{tag} signing failed (exit 255): # -- CA certificate missing? --")
    expect(sandbox.file(dn, '.crt')).to be_nil
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CSR signing failed')
    expect(status['statuscode']).to eq(255)
    expect(status['stdout']).to include('CA certificate missing?')
  end

  it 'logs an unreadable certificate' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account
    base = sandbox.write_existing(domain: dn, csr_pem: csr_pem, crt_days_left: 60)
    File.write(File.join(base, "#{dn}.crt"), 'garbage')
    File.write(File.join(base, "#{dn}_ca.pem"), 'garbage')

    stdout, _stderr, process = sandbox.run(env: info_env)

    expect(process.exitstatus).to eq(0)
    expect(stdout).to include("#{tag} requesting certificate: certificate unreadable, CA chain unreadable")
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 'never logs environment values' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem, env: { 'CF_API_TOKEN' => 'SUPERSECRET' })
    sandbox.register_account

    stdout, stderr, = sandbox.run('--debug')

    expect(stdout).not_to include('SUPERSECRET')
    expect(stderr).not_to include('SUPERSECRET')
    expect(stdout).to include('CF_API_TOKEN')
    expect(stdout).to include("#{tag} checking request (base filename #{dn})")
  end

  it 'processes all requests even if one fails' do
    other_dn = 'other.example.com'
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: sandbox.csr(OpenSSL::PKey::RSA.new(2048)))
    sandbox.add_request(fqdn: fqdn, domain: other_dn, csr_pem: csr_pem)
    sandbox.register_account

    stdout, _stderr, process = sandbox.run(env: info_env)

    expect(process.exitstatus).to eq(0)
    expect(stdout).to include("#{tag} CSR rejected by key policy: RSA key with 2048 bits")
    expect(stdout).to include("[#{fqdn}/#{other_dn}] requesting certificate: new CSR")
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(255)
    expect(status_for(sandbox, fqdn, other_dn)['statuscode']).to eq(0)
    expect(sandbox.file(other_dn, '.crt')).not_to be_nil
    expect(sandbox.monitoring.lines.first.chomp).to eq('CRITICAL')
    expect(sandbox.monitoring).to include('dehydrated certificates: OK: 1, FAILED: 1')
  end

  it 'logs a run summary' do
    other_dn = 'other.example.com'
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: sandbox.csr(OpenSSL::PKey::RSA.new(2048)))
    sandbox.add_request(fqdn: fqdn, domain: other_dn, csr_pem: csr_pem)
    sandbox.register_account

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(stdout).to match(%r{starting run: 2 requests from .*requests\.json})
    expect(stdout).to match(%r{run finished in \d+\.\ds: 1 ok, 1 failed, 1 certificates issued})
    expect(stdout).to include('WARN run finished in')
  end

  it 'logs the run summary at info level when nothing failed' do
    sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    sandbox.register_account

    stdout, _stderr, = sandbox.run(env: info_env)

    expect(stdout).to match(%r{INFO run finished in \d+\.\ds: 1 ok, 0 failed, 1 certificates issued})
  end

  it 'logs unexpected exceptions with request context' do
    base = sandbox.add_request(fqdn: fqdn, domain: dn, csr_pem: csr_pem)
    # a regular file where the request directory belongs makes FileUtils.mkdir_p
    # inside prepare_files raise Errno::EEXIST.
    FileUtils.mkdir_p(File.dirname(base))
    File.write(base, 'not a directory')

    stdout, _stderr, process = sandbox.run(env: info_env)

    expect(process.exitstatus).not_to eq(0)
    expect(stdout).to include("#{tag} unexpected error: Errno::EEXIST")
    expect(File.exist?(File.join(sandbox.root, 'status.json'))).to be(false)
  end
end
