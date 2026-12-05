# Deploy collected certificate and CA files.
#
# Declared by dehydrated::certificate for every certificate, also before
# the first certificate has been issued; files are only managed once the
# certificate is available.
#
# Subscribe your services to Dehydrated::Certificate::Deploy[$dn]: it only
# sends refresh events when the deployed certificate, key, chain or pfx
# files change, not when only the CSR or a staged key changes.
# Declaring it yourself and its parameters are not part of the public API.
#
# @summary Deploy collected certificate and CA files.
#
# @param ensure
# present/absent
# absent removes all related files!
#
# @param dn
# Certificate DN
#
# @param key_password
# Password of the key if needed to access it.
#
# @param custom_base_filename
# Custom base filename to use for the certificate files.
#
# @example Reload a service when the deployed files change
#   service { 'haproxy':
#     subscribe => Dehydrated::Certificate::Deploy['test.example.com'],
#   }
#
define dehydrated::certificate::deploy (
  Enum['present', 'absent'] $ensure = 'present',
  Dehydrated::DN $dn = $name,
  Optional[String] $key_password = undef,
  Optional[String] $custom_base_filename = undef,
) {
  if ! defined(Class['dehydrated']) {
    fail('You must include the dehydrated base class first.')
  }

  include dehydrated
  require dehydrated::setup

  if $custom_base_filename {
    $base_filename = $custom_base_filename
  } else {
    $dehydrated_domains = $facts['dehydrated_domains']
    if $dehydrated_domains =~ Hash and $dehydrated_domains[$dn] =~ Hash {
      $_config = $dehydrated_domains[$dn]
      $base_filename = $_config['base_filename']
    } else {
      $base_filename = regsubst($dn, '^\*', '_wildcard_')
    }
  }

  $base_dir = $dehydrated::base_dir
  $csr_dir  = $dehydrated::csr_dir
  $key_dir  = $dehydrated::key_dir
  $crt_dir  = $dehydrated::crt_dir

  $cnf = "${base_dir}/${base_filename}.cnf"
  $crt = "${crt_dir}/${base_filename}.crt"
  $key = "${key_dir}/${base_filename}.key"
  $pfx = "${key_dir}/${base_filename}.pfx"
  $csr = "${csr_dir}/${base_filename}.csr"
  $dh  = "${crt_dir}/${base_filename}.dh"
  $ca = "${crt_dir}/${base_filename}_ca.pem"

  $crt_full_chain = "${crt_dir}/${base_filename}_fullchain.pem"
  $crt_full_chain_with_key = "${key_dir}/${base_filename}_fullchain_with_key.pem"

  $ready = $dn in $dehydrated::ready_for_merge

  if ($ensure == 'present' and $ready) {
    realize(Dehydrated::Certificate::Dh[$base_filename])

    $ca_info = $dehydrated::transfer_files[$ca]
    if $ca_info {
      file { $ca:
        ensure  => file,
        owner   => $ca_info['owner'],
        group   => $ca_info['group'],
        mode    => '0644',
        content => $ca_info['content'],
      }
    }

    $crt_info = $dehydrated::transfer_files[$crt]
    if $crt_info {
      file { $crt:
        ensure  => file,
        owner   => $crt_info['owner'],
        group   => $crt_info['group'],
        mode    => '0644',
        content => $crt_info['content'],
        # a staged key (see dehydrated_key) is promoted once its certificate
        # is deployed, so key, certificate and bundles change in the same run.
        before  => Dehydrated_key[$key],
      }
    }

    Concat {
      owner => $dehydrated::user,
      group => $dehydrated::group,
    }

    concat { $crt_full_chain :
      mode => '0644',
    }
    concat { $crt_full_chain_with_key :
      mode => '0640',
    }

    concat::fragment { "${dn}_key" :
      target  => $crt_full_chain_with_key,
      source  => $key,
      order   => '01',
      require => Dehydrated_key[$key],
    }
    concat::fragment { "${dn}_key_linebreak" :
      target  => $crt_full_chain_with_key,
      content => "\n\n",
      order   => '02',
      require => Dehydrated_key[$key],
    }
    concat::fragment { "${dn}_fullchain" :
      target    => $crt_full_chain_with_key,
      source    => $crt_full_chain,
      order     => '10',
      subscribe => Concat[$crt_full_chain],
    }

    concat::fragment { "${dn}_crt" :
      target  => $crt_full_chain,
      source  => $crt,
      order   => '10',
      require => File[$crt],
    }
    concat::fragment { "${dn}_crt_linebreak" :
      target  => $crt_full_chain,
      content => "\n\n",
      order   => '11',
      require => File[$crt],
    }

    concat::fragment { "${dn}_dh" :
      target  => $crt_full_chain,
      source  => $dh,
      order   => '30',
      require => File[$dh],
    }
    concat::fragment { "${dn}_dh_linebreak" :
      target  => $crt_full_chain,
      content => "\n",
      order   => '31',
      require => File[$dh],
    }

    concat::fragment { "${dn}_ca" :
      target  => $crt_full_chain,
      source  => $ca,
      order   => '50',
      require => File[$ca],
    }

    if ($dehydrated::build_pfx_files) {
      $dehydrated_pfx_ensure = 'present'
      dehydrated_pfx { $pfx:
        ensure        => 'present',
        pkcs12_name   => $dn,
        key_password  => $key_password,
        password      => $key_password,
        ca            => $ca,
        certificate   => $crt,
        private_key   => $key,
        mac_algorithm => $dehydrated::pkcs12_mac_algorithm,
        certpbe       => $dehydrated::pkcs12_certpbe,
        keypbe        => $dehydrated::pkcs12_keypbe,
        require       => [
          File[$crt],
          File[$ca],
          File[$key],
          Dehydrated_key[$key],
        ],
        subscribe     => Concat[$crt_full_chain_with_key],
      }
    } else {
      file { $pfx:
        ensure => absent,
      }
    }
  } elsif ($ensure == 'absent') {
    $cert_files = [
      $cnf,
      $crt,
      $key,
      $pfx,
      $csr,
      $ca,

      $crt_full_chain,
      $crt_full_chain_with_key,
    ]
    file { $cert_files:
      ensure => absent,
    }

    file { $dh:
      ensure => absent,
    }
  }
}
