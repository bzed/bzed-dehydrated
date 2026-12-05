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

  after { sandbox.cleanup }

  def registration_call(base, dn)
    "--config #{File.join(base, "#{dn}.config")} --accept-terms --register"
  end

  def sign_call(base, dn)
    "--config #{File.join(base, "#{dn}.config")} --signcsr #{File.join(base, "#{dn}.csr")}"
  end

  def status_for(sandbox, fqdn, dn)
    sandbox.status.fetch(fqdn).fetch(dn)
  end

  it 'signs a new request' do
    base = sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)

    _stdout, _stderr, process = sandbox.run

    expect(process.exitstatus).to eq(0)
    expect(sandbox.calls).to eq([registration_call(base, dn), sign_call(base, dn)])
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
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(dn: dn, csr_pem: csr_pem, crt_days_left: 60)
    crt = sandbox.file(dn, '.crt')
    ca = sandbox.file(dn, '_ca.pem')

    _stdout, _stderr, process = sandbox.run

    expect(process.exitstatus).to eq(0)
    expect(sandbox.calls).to eq([])
    expect(sandbox.file(dn, '.crt')).to eq(crt)
    expect(sandbox.file(dn, '_ca.pem')).to eq(ca)

    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CRT/CA uptodate')
    expect(status['statuscode']).to eq(0)
  end

  it 're-signs when the CSR changed' do
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(dn: dn, csr_pem: sandbox.csr(cn: 'old.example.com'), crt_days_left: 60)

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(sandbox.file(dn, '.csr')).to eq(csr_pem)
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 're-signs when the certificate expires within 30 days' do
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(dn: dn, csr_pem: csr_pem, crt_days_left: 10)

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 're-signs when the CA chain expires within 30 days' do
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)
    sandbox.register_account
    sandbox.write_existing(dn: dn, csr_pem: csr_pem, crt_days_left: 60, ca_days_left: 10)

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 're-signs when the SANs changed' do
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem, sans: [dn, "www.#{dn}"])
    sandbox.register_account
    sandbox.write_existing(
      dn: dn,
      csr_pem: csr_pem,
      crt_days_left: 60,
      config: {
        'letsencrypt_ca_hash' => JobRunnerSandbox::CA_HASH,
        'dn' => dn,
        'subject_alternative_names' => [dn],
      },
    )

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).not_to be_empty
    expect(JSON.parse(sandbox.file(dn, '.json'))['subject_alternative_names']).to eq([dn, "www.#{dn}"])
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(0)
  end

  it 'reports a failed account registration' do
    sandbox.fake_dehydrated(register_exit: 1)
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).to be_empty
    expect(sandbox.file(dn, '.crt')).to be_nil
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Account registration failed')
    expect(status['statuscode']).to eq(1)
    expect(sandbox.monitoring.lines.first.chomp).to eq('CRITICAL')
  end

  it 'rejects weak CSRs without touching files' do
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: sandbox.csr(OpenSSL::PKey::RSA.new(2048)))
    sandbox.register_account
    stored = sandbox.csr(cn: 'stored.example.com')
    sandbox.write_existing(dn: dn, csr_pem: stored, crt_days_left: 60)

    sandbox.run

    expect(sandbox.calls).to eq([])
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
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem, sans: [dn, "www.#{dn}"], validation_hook: hook)
    sandbox.register_account

    _stdout, _stderr, process = sandbox.run

    expect(process.exitstatus).to eq(0)
    expect(File.readlines(arguments, chomp: true)).to eq([dn, dn, "www.#{dn}"])
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CRT/CA uptodate')
    expect(status['statuscode']).to eq(0)
  end

  it 'reports a failing domain validation hook' do
    hook = File.join(sandbox.root, 'validate.sh')
    File.write(hook, "#!/bin/sh\nexit 3\n")
    File.chmod(0o755, hook)
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem, validation_hook: hook)
    sandbox.register_account

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).to be_empty
    expect(sandbox.file(dn, '.crt')).to be_nil
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Domain validation hook failed')
    expect(status['statuscode']).to eq(3)
  end

  it 'reports a missing dehydrated hook' do
    sandbox.add_request(
      fqdn: fqdn,
      dn: dn,
      csr_pem: csr_pem,
      hook: File.join(sandbox.root, 'hooks', 'missing-hook.sh'),
    )
    sandbox.register_account

    sandbox.run

    expect(sandbox.calls.grep(%r{--signcsr})).to be_empty
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('Configured Dehydrated hook does not exist or is not executable')
    expect(status['statuscode']).to eq(255)
  end

  it 'reports missing CA certificates in the dehydrated output' do
    sandbox.fake_dehydrated(sign_certs: 1)
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: csr_pem)
    sandbox.register_account

    sandbox.run

    expect(sandbox.file(dn, '.crt')).to be_nil
    status = status_for(sandbox, fqdn, dn)
    expect(status['error_message']).to eq('CSR signing failed')
    expect(status['statuscode']).to eq(255)
    expect(status['stdout']).to include('CA certificate missing?')
  end

  it 'processes all requests even if one fails' do
    other_dn = 'other.example.com'
    sandbox.add_request(fqdn: fqdn, dn: dn, csr_pem: sandbox.csr(OpenSSL::PKey::RSA.new(2048)))
    sandbox.add_request(fqdn: fqdn, dn: other_dn, csr_pem: csr_pem)
    sandbox.register_account

    _stdout, _stderr, process = sandbox.run

    expect(process.exitstatus).to eq(0)
    expect(status_for(sandbox, fqdn, dn)['statuscode']).to eq(255)
    expect(status_for(sandbox, fqdn, other_dn)['statuscode']).to eq(0)
    expect(sandbox.file(other_dn, '.crt')).not_to be_nil
    expect(sandbox.monitoring.lines.first.chomp).to eq('CRITICAL')
    expect(sandbox.monitoring).to include('dehydrated certificates: OK: 1, FAILED: 1')
  end
end
