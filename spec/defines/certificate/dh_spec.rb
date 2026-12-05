# frozen_string_literal: true

require 'spec_helper'

describe 'dehydrated::certificate::dh' do
  let(:pre_condition) do
    <<~PUPPET
      function puppetdb_query(String[1] $data) {
        return [
        ]
      }
      class { "dehydrated" : dehydrated_host => $facts["fqdn"] }
    PUPPET
  end
  let(:title) { 'dh.certificate.dehydrated' }
  let(:params) do
    { 'dn' => 'dh.certificate.dehydrated', 'dh_param_size' => 1024 }
  end

  on_supported_os.each do |os, os_facts|
    context "on #{os}" do
      next if os_facts[:kernel] == 'windows'

      let(:facts) { os_facts }

      it { is_expected.to compile }

      it 'raises DH param sizes below 2048 (stale facts) to 2048' do
        expect(catalogue.resources.find { |r| r.type == 'Dehydrated_dhparam' }[:size]).to eq(2048)
      end

      context 'with dh_param_size 4096' do
        let(:params) { super().merge({ 'dh_param_size' => 4096 }) }

        it { expect(catalogue.resources.find { |r| r.type == 'Dehydrated_dhparam' }[:size]).to eq(4096) }
      end
    end
  end
end
