# frozen_string_literal: true

require 'spec_helper'

describe 'dehydrated::setup::dehydrated_host' do
  let(:pre_condition) do
    <<~PUPPET
      function puppetdb_query(String[1] $data) {
        return [
        ]
      }
      function assert_private() {
      }
      class { 'dehydrated' : dehydrated_host => $facts['networking']['fqdn'] }
    PUPPET
  end

  on_supported_os.each do |os, os_facts|
    next if os_facts[:kernel] == 'windows'

    context "on #{os}" do
      let(:facts) { os_facts }

      it { is_expected.to compile.with_all_deps }

      it { is_expected.to contain_class('dehydrated::setup') }

      it { is_expected.to contain_file('/opt/dehydrated').with_ensure('directory') }
      it { is_expected.to contain_file('/opt/dehydrated/requests').with_ensure('directory') }
      it { is_expected.to contain_file('/opt/dehydrated/hooks').with_ensure('directory') }

      it {
        is_expected.to contain_systemd__timer('dehydrated_host_script.timer').with(
          'active'          => true,
          'enable'          => true,
          'timer_content'   => %r{Unit=dehydrated_host_script\.service},
          'service_content' => %r{User=dehydrated\nGroup=dehydrated\nSyslogIdentifier=dehydrated-job-runner\nEnvironment="PATH=/opt/puppetlabs/puppet/bin:.*"\nEnvironment="DEHYDRATED_LOG_LEVEL=info"\nEnvironment="LANG=C\.UTF-8"\nExecStart=/opt/puppetlabs/puppet/bin/ruby /opt/dehydrated/dehydrated_job_runner\.rb /opt/dehydrated/config\.json},
        )
      }

      context 'with a custom job runner log level' do
        let(:pre_condition) do
          <<~PUPPET
            function puppetdb_query(String[1] $data) {
              return [
              ]
            }
            function assert_private() {
            }
            class { 'dehydrated' :#{' '}
              dehydrated_host => $facts['networking']['fqdn'],
              job_runner_log_level => 'debug'
            }
          PUPPET
        end

        it {
          is_expected.to contain_systemd__timer('dehydrated_host_script.timer').with(
            'service_content' => %r{\nEnvironment="DEHYDRATED_LOG_LEVEL=debug"\n},
          )
        }
      end

      context 'with a puppetlabs puppet installation' do
        let(:facts) { os_facts.merge(puppet_vardir: '/opt/puppetlabs/puppet/cache') }

        it {
          is_expected.to contain_systemd__timer('dehydrated_host_script.timer').with(
            'service_content' => %r{\nExecStart=/opt/puppetlabs/puppet/bin/ruby /opt/dehydrated/dehydrated_job_runner\.rb },
          )
        }
      end

      context 'with a system puppet installation' do
        let(:facts) { os_facts.merge(puppet_vardir: '/var/lib/puppet') }

        it {
          is_expected.to contain_systemd__timer('dehydrated_host_script.timer').with(
            'service_content' => %r{\nExecStart=/usr/bin/ruby /opt/dehydrated/dehydrated_job_runner\.rb },
          )
        }
      end

      context 'with a custom job runner ruby' do
        let(:pre_condition) do
          <<~PUPPET
            function puppetdb_query(String[1] $data) {
              return [
              ]
            }
            function assert_private() {
            }
            class { 'dehydrated' :#{' '}
              dehydrated_host => $facts['networking']['fqdn'],
              job_runner_ruby => '/usr/bin/ruby'
            }
          PUPPET
        end

        it {
          is_expected.to contain_systemd__timer('dehydrated_host_script.timer').with(
            'service_content' => %r{\nExecStart=/usr/bin/ruby /opt/dehydrated/dehydrated_job_runner\.rb },
          )
        }
      end

      it { is_expected.to contain_cron('dehydrated_host_script').with_ensure('absent') }

      context 'with custom git configuration' do
        let(:pre_condition) do
          <<~PUPPET
            function puppetdb_query(String[1] $data) {
              return [
              ]
            }
            function assert_private() {
            }
            class { 'dehydrated' :#{' '}
              dehydrated_host => $facts['networking']['fqdn'],
              dehydrated_git_url => 'https://internal.git/dehydrated',
              dehydrated_git_tag => 'v1.0.0'
            }
          PUPPET
        end

        it { is_expected.to contain_vcsrepo('/opt/dehydrated/dehydrated').with_source('https://internal.git/dehydrated') }
        it { is_expected.to contain_vcsrepo('/opt/dehydrated/dehydrated').with_revision('v1.0.0') }
      end

      context 'with custom base directory' do
        let(:pre_condition) do
          <<~PUPPET
            function puppetdb_query(String[1] $data) {
              return [
              ]
            }
            function assert_private() {
            }
            class { 'dehydrated' :#{' '}
              dehydrated_host => $facts['networking']['fqdn'],
              dehydrated_base_dir => '/custom/dehydrated'
            }
          PUPPET
        end

        it { is_expected.to contain_file('/custom/dehydrated').with_ensure('directory') }
        it { is_expected.to contain_file('/custom/dehydrated/requests').with_ensure('directory') }
      end

      context 'with package management' do
        it { is_expected.to contain_package('jq') }
      end

      context 'with custom user and group' do
        let(:pre_condition) do
          <<~PUPPET
            function puppetdb_query(String[1] $data) {
              return [
              ]
            }
            function assert_private() {
            }
            class { 'dehydrated' :#{' '}
              dehydrated_host => $facts['networking']['fqdn'],
              dehydrated_user => 'customuser',
              dehydrated_group => 'customgroup'
            }
          PUPPET
        end

        it { is_expected.to contain_file('/opt/dehydrated').with_owner('customuser') }
        it { is_expected.to contain_file('/opt/dehydrated/requests').with_owner('customuser') }
      end
    end
  end
end
