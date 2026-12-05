# frozen_string_literal: true

require 'spec_helper'
require 'openssl'
require 'stringio'

load File.expand_path('../../../files/dehydrated_job_runner.rb', __dir__)

describe 'dehydrated_job_runner' do
  def csr_for(key)
    request = OpenSSL::X509::Request.new
    request.subject = OpenSSL::X509::Name.parse('/CN=test.example.com')
    request.public_key = key.is_a?(OpenSSL::PKey::EC) ? OpenSSL::PKey.read(key.public_to_der) : key.public_key
    request.sign(key, OpenSSL::Digest.new('SHA256'))
    request.to_pem
  end

  describe 'csr_policy_violation' do
    it 'accepts RSA 3072' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::RSA.new(3072)))).to be_nil
    end

    it 'accepts P-384' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::EC.generate('secp384r1')))).to be_nil
    end

    it 'rejects RSA 2048' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::RSA.new(2048)))).to match(%r{2048 bits})
    end

    it 'rejects P-256' do
      expect(csr_policy_violation(csr_for(OpenSSL::PKey::EC.generate('prime256v1')))).to match(%r{prime256v1})
    end

    it 'rejects garbage' do
      expect(csr_policy_violation('not a csr')).to match(%r{could not be parsed})
    end

    it 'rejects empty CSRs' do
      expect(csr_policy_violation(nil)).to eq('CSR is empty')
    end
  end

  describe 'with_environment' do
    before do
      ENV['DEHYDRATED_SPEC_EXISTING'] = 'old'
      ENV.delete('DEHYDRATED_SPEC_NEW')
    end

    after do
      ENV.delete('DEHYDRATED_SPEC_EXISTING')
      ENV.delete('DEHYDRATED_SPEC_NEW')
    end

    let(:env) { { 'DEHYDRATED_SPEC_EXISTING' => 'new', 'DEHYDRATED_SPEC_NEW' => 'secret' } }

    it 'sets the variables inside the block' do
      inside = with_environment(env) { [ENV.fetch('DEHYDRATED_SPEC_EXISTING', nil), ENV.fetch('DEHYDRATED_SPEC_NEW', nil)] }
      expect(inside).to eq(%w[new secret])
    end

    it 'restores the previous environment afterwards' do
      with_environment(env) { nil }
      expect(ENV.fetch('DEHYDRATED_SPEC_EXISTING', nil)).to eq('old')
      expect(ENV).not_to have_key('DEHYDRATED_SPEC_NEW')
    end

    it 'restores the environment when the block raises' do
      expect { with_environment(env) { raise 'boom' } }.to raise_error(RuntimeError, 'boom')
      expect(ENV).not_to have_key('DEHYDRATED_SPEC_NEW')
    end

    it 'returns the block value' do
      expect(with_environment(nil) { 42 }).to eq(42)
    end
  end

  describe 'parse_log_level' do
    it 'parses the supported level names case-insensitively' do
      expect(parse_log_level('debug')).to eq(Logger::DEBUG)
      expect(parse_log_level('INFO')).to eq(Logger::INFO)
      expect(parse_log_level('warn')).to eq(Logger::WARN)
      expect(parse_log_level('Warning')).to eq(Logger::WARN)
      expect(parse_log_level('error')).to eq(Logger::ERROR)
    end

    it 'returns nil for unknown values' do
      expect(parse_log_level('verbose')).to be_nil
      expect(parse_log_level(nil)).to be_nil
    end
  end

  describe 'build_logger' do
    let(:io) { StringIO.new }

    it 'maps journald priorities' do
      logger = build_logger(io, level: Logger::DEBUG, journald: true)

      logger.debug('debugging')
      logger.info('fine')
      logger.warn('careful')
      logger.error('broken')

      expect(io.string).to eq("<7>debugging\n<6>fine\n<4>careful\n<3>broken\n")
    end

    it 'prefixes every line of a multi-line message' do
      logger = build_logger(io, level: Logger::ERROR, journald: true)

      logger.error("a\nb")

      expect(io.string).to eq("<3>a\n<3>b\n")
    end

    it 'uses a readable format without JOURNAL_STREAM' do
      logger = build_logger(io, level: Logger::INFO, journald: false)

      logger.info('hello')

      expect(io.string).to match(%r{\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d INFO hello\n\z})
    end

    it 'filters below the configured level' do
      logger = build_logger(io, level: Logger::WARN, journald: true)

      logger.info('skipped')
      logger.warn('kept')

      expect(io.string).to eq("<4>kept\n")
    end
  end

  describe 'log' do
    around do |example|
      previous = RunnerLog.logger
      RunnerLog.logger = nil
      example.run
    ensure
      RunnerLog.logger = previous
    end

    it 'builds an info logger lazily and reuses it' do
      expect(log).to be_a(Logger)
      expect(log.level).to eq(Logger::INFO)
      expect(log).to be(RunnerLog.logger)
    end
  end

  describe 'configure_logging' do
    around do |example|
      previous = RunnerLog.logger
      example.run
    ensure
      RunnerLog.logger = previous
    end

    it 'defaults to info' do
      expect { configure_logging([], {}) }.not_to output.to_stdout

      expect(RunnerLog.logger.level).to eq(Logger::INFO)
    end

    it 'reads the level from DEHYDRATED_LOG_LEVEL' do
      expect { configure_logging([], { 'DEHYDRATED_LOG_LEVEL' => 'WARNING' }) }.not_to output.to_stdout

      expect(RunnerLog.logger.level).to eq(Logger::WARN)
    end

    it 'enables debug with --debug and removes the flag from argv' do
      argv = ['config.json', '--debug']

      expect { configure_logging(argv, {}) }.not_to output.to_stdout

      expect(argv).to eq(['config.json'])
      expect(RunnerLog.logger.level).to eq(Logger::DEBUG)
    end

    it 'lets --debug win over DEHYDRATED_LOG_LEVEL' do
      argv = ['--debug']

      expect { configure_logging(argv, { 'DEHYDRATED_LOG_LEVEL' => 'error' }) }.not_to output.to_stdout

      expect(RunnerLog.logger.level).to eq(Logger::DEBUG)
    end

    it 'falls back to info on an invalid level with one warning' do
      expect { configure_logging([], { 'DEHYDRATED_LOG_LEVEL' => 'verbose' }) }
        .to output(%r{\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d WARN invalid DEHYDRATED_LOG_LEVEL "verbose", using info\n\z}).to_stdout

      expect(RunnerLog.logger.level).to eq(Logger::INFO)
    end

    it 'stays silent about an invalid level when --debug wins' do
      expect { configure_logging(['--debug'], { 'DEHYDRATED_LOG_LEVEL' => 'verbose' }) }.not_to output.to_stdout

      expect(RunnerLog.logger.level).to eq(Logger::DEBUG)
    end
  end
end
