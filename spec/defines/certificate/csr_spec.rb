# frozen_string_literal: true

require 'spec_helper'

describe 'dehydrated::certificate::csr' do
  let(:pre_condition) do
    <<~PUPPET
      function puppetdb_query(String[1] $data) {
        return [
        ]
      }
      class { "dehydrated" : dehydrated_host => $facts["fqdn"] }
    PUPPET
  end
  let(:title) { 'test.example.com' }
  let(:params) do
    {
      'dn' => 'test.example.com',
      'subject_alternative_names' => ['www.test.example.com'],
    }
  end

  on_supported_os.each do |os, os_facts|
    next if os_facts[:kernel] == 'windows'

    context "on #{os}" do
      let(:facts) { os_facts }
      let(:base_dir) { (os_facts[:os]['family'] == 'Debian') ? '/etc/dehydrated' : '/etc/pki/dehydrated' }

      it { is_expected.to compile.with_all_deps }

      it { is_expected.to contain_dehydrated_key("#{base_dir}/private/test.example.com.key") }
      it { is_expected.to contain_dehydrated_fingerprint("#{base_dir}/private/test.example.com.key.fingerprint") }
      it { is_expected.to contain_dehydrated_csr("#{base_dir}/csr/test.example.com.csr") }

      context 'with key_password' do
        let(:params) do
          super().merge({
                          'key_password' => 'secret',
                        })
        end

        it { is_expected.to contain_dehydrated_key("#{base_dir}/private/test.example.com.key").with_password('secret') }
        it { is_expected.to contain_dehydrated_fingerprint("#{base_dir}/private/test.example.com.key.fingerprint").with_password('secret') }
        it { is_expected.to contain_dehydrated_csr("#{base_dir}/csr/test.example.com.csr").with_password('secret') }
      end

      context 'with different algorithm' do
        let(:params) do
          super().merge({
                          'algorithm' => 'secp384r1',
                        })
        end

        it { is_expected.to contain_dehydrated_key("#{base_dir}/private/test.example.com.key").with_algorithm('secp384r1') }
        it { is_expected.to contain_dehydrated_csr("#{base_dir}/csr/test.example.com.csr").with_algorithm('secp384r1') }
      end

      context 'with P-256 algorithm' do
        let(:params) { super().merge({ 'algorithm' => 'prime256v1' }) }

        it { is_expected.to compile.and_raise_error(%r{algorithm}) }
      end

      context 'with RSA key size below 3072' do
        let(:params) { super().merge({ 'size' => 2048 }) }

        it { is_expected.to compile.and_raise_error(%r{size}) }
      end

      context 'with SHA256 digest' do
        let(:params) { super().merge({ 'digest' => 'SHA256' }) }

        it { is_expected.to contain_dehydrated_csr("#{base_dir}/csr/test.example.com.csr").with_digest('SHA256') }
      end

      %w[MD5 SHA1 SHA SHA224].each do |weak_digest|
        context "with #{weak_digest} digest" do
          let(:params) { super().merge({ 'digest' => weak_digest }) }

          it { is_expected.to compile.and_raise_error(%r{digest}) }
        end
      end

      context 'with RSA key size 4096' do
        let(:params) { super().merge({ 'size' => 4096 }) }

        it { is_expected.to contain_dehydrated_key("#{base_dir}/private/test.example.com.key").with_size(4096) }
      end

      context 'with custom filenames' do
        let(:params) do
          super().merge({
                          'base_filename' => 'custom_name',
                          'csr_filename' => 'custom.csr',
                          'key_filename' => 'custom.key',
                        })
        end

        it { is_expected.to contain_dehydrated_key("#{base_dir}/private/custom_name.key") }
        it { is_expected.to contain_dehydrated_csr("#{base_dir}/csr/custom_name.csr") }
      end

      context 'with ensure => absent' do
        let(:params) do
          super().merge({
                          'ensure' => 'absent',
                        })
        end

        it { is_expected.to contain_file("#{base_dir}/private/test.example.com.key").with_ensure('absent') }
        it { is_expected.to contain_file("#{base_dir}/csr/test.example.com.csr").with_ensure('absent') }
      end

      context 'with file permissions' do
        it { is_expected.to contain_file("#{base_dir}/private/test.example.com.key").with_mode('0640') }
        it { is_expected.to contain_file("#{base_dir}/csr/test.example.com.csr").with_mode('0644') }
      end

      context 'with custom user and group' do
        let(:pre_condition) do
          <<~PUPPET
            function puppetdb_query(String[1] $data) {
              return [
              ]
            }
            class { "dehydrated" :#{' '}
              dehydrated_host => $facts["fqdn"],
              user => 'customuser',
              group => 'customgroup'
            }
          PUPPET
        end

        it { is_expected.to contain_file("#{base_dir}/private/test.example.com.key").with_owner('customuser') }
        it { is_expected.to contain_file("#{base_dir}/csr/test.example.com.csr").with_owner('customuser') }
      end
    end
  end
end
