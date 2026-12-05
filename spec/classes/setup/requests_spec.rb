# frozen_string_literal: true

require 'spec_helper'

describe 'dehydrated::setup::requests' do
  let(:pre_condition) do
    <<~PUPPET
      function assert_private() {
      }
      function puppetdb_query(String[1] $data) {
        return [
        ]
      }
    PUPPET
  end

  on_supported_os.each do |os, os_facts|
    next if os_facts[:kernel] == 'windows'

    context "on #{os}" do
      let(:facts) { os_facts }

      it { is_expected.to compile.with_all_deps }

      context 'with requests for known and removed (ACMEv1) CAs' do
        let(:pre_condition) do
          <<~PUPPET
            function assert_private() {
            }
            function puppetdb_query(String[1] $data) {
              $config = {
                'base_filename' => 'ok.example.com',
                'subject_alternative_names' => ['ok.example.com'],
                'dehydrated_environment' => {},
                'challengetype' => 'dns-01',
                'csr' => 'CSR',
              }
              return [
                {
                  'title' => 'host-ok.example.com', 'certname' => 'host.example.com',
                  'parameters.request_fqdn' => 'host.example.com', 'parameters.dn' => 'ok.example.com',
                  'parameters.config' => $config + { 'letsencrypt_ca' => 'v2-production' },
                },
                {
                  'title' => 'host-old.example.com', 'certname' => 'host.example.com',
                  'parameters.request_fqdn' => 'host.example.com', 'parameters.dn' => 'old.example.com',
                  'parameters.config' => $config + { 'letsencrypt_ca' => 'production', 'base_filename' => 'old.example.com' },
                },
              ]
            }
          PUPPET
        end

        it { is_expected.to compile.with_all_deps }

        it 'only contains the request for the known CA' do
          requests_file = catalogue.resources.find { |r| r.type == 'File' && r.title.end_with?('requests.json') }
          content = JSON.parse(requests_file[:content])
          expect(content['host.example.com'].keys).to eq(['ok.example.com'])
        end
      end
    end
  end
end
