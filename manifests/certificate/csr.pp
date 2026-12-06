# Manages the key files and creates the CSRs for the configured domains and
# subject alternative names.
#
# @summary Creates the key and the CSR.
#
# @param dn
#   The common name of the certificate.
#
# @param subject_alternative_names
#   Array of subject alternative names for the CSR.
#
# @param base_filename
#   The base filename of the CSR and of the key. Defaults to `$name`.
#
# @param csr_filename
#   Filename of the CSR file. Defaults to `${name}.csr`.
#
# @param key_filename
#   Filename of the key file. Defaults to `${name}.key`.
#
# @param algorithm
#   The key algorithm. Supported: `rsa` and `secp384r1`. Defaults to `rsa`.
#
# @param country
#   The country to write into the CSR. Let's Encrypt does not use it.
#   Defaults to undef.
#
# @param state
#   The state to write into the CSR. Let's Encrypt does not use it.
#   Defaults to undef.
#
# @param locality
#   The locality to write into the CSR. Let's Encrypt does not use it.
#   Defaults to undef.
#
# @param organization
#   The organization to write into the CSR. Let's Encrypt does not use it.
#   Defaults to undef.
#
# @param organizational_unit
#   The organizational unit to write into the CSR. Let's Encrypt does not use it.
#   Defaults to undef.
#
# @param email_address
#   The email address to write into the CSR. Let's Encrypt does not use it.
#   Defaults to undef.
#
# @param key_password
#   Password to read and to write the key.
#   Defaults to undef, which sets no password.
#
# @param ensure
#   Set to `absent` to remove the key and the CSR. Defaults to `present`.
#
# @param force
#   Set to `true` to replace a CSR that does not match the key or the names.
#   Defaults to `true`.
#
# @param size
#   Size of a new RSA key in bits. Must be 3072 or more.
#   Defaults to undef, which uses the default of `dehydrated_key` (3072 bits).
#
# @param digest
#   The digest to sign the CSR with: `SHA256`, `SHA384` or `SHA512`.
#   The module does not accept `MD2/4/5`, `SHA1` or `SHA224`.
#   Defaults to `SHA512`.
#
# @example
#   dehydrated::certificate::csr { '_wildcard_.example.com':
#     subject_alternative_names => [],
#     dn                        => '*.example.com',
#   }
#
# @api private
#
define dehydrated::certificate::csr (
  Dehydrated::DN $dn,
  Array[Dehydrated::DN] $subject_alternative_names,
  String $base_filename = $name,
  String $csr_filename = "${name}.csr",
  String $key_filename = "${name}.key",
  Dehydrated::Algorithm $algorithm = 'rsa',
  Optional[String] $country = undef,
  Optional[String] $state = undef,
  Optional[String] $locality = undef,
  Optional[String] $organization = undef,
  Optional[String] $organizational_unit = undef,
  Optional[String] $email_address = undef,
  Optional[String] $key_password = undef,
  Enum['present', 'absent'] $ensure = 'present',
  Boolean $force = true,
  Optional[Integer[3072]] $size = undef,
  Pattern[/\ASHA-?(256|384|512)\z/] $digest = 'SHA512',
) {
  if ! defined(Class['dehydrated']) {
    fail('You must include the dehydrated base class first.')
  }

  require dehydrated::setup

  $base_dir = $dehydrated::base_dir
  $csr_dir  = $dehydrated::csr_dir
  $key_dir  = $dehydrated::key_dir
  $crt_dir  = $dehydrated::crt_dir

  $crt = "${crt_dir}/${base_filename}.crt"
  $key = "${key_dir}/${base_filename}.key"
  $csr = "${csr_dir}/${base_filename}.csr"
  $dh  = "${crt_dir}/${base_filename}.dh"
  $fingerprint = "${key}.fingerprint"

  if ($ensure == 'present') {
    dehydrated_key { $key :
      ensure      => $ensure,
      algorithm   => $algorithm,
      password    => $key_password,
      size        => $size,
      # a staged replacement key is promoted once this certificate matches it
      certificate => $crt,
      require     => File[$key_dir],
      before      => File[$key],
    }
    dehydrated_fingerprint { $fingerprint :
      ensure      => $ensure,
      private_key => $key,
      password    => $key_password,
      require     => Dehydrated_key[$key],
    }
    dehydrated_csr { $csr :
      ensure                    => $ensure,
      private_key               => $key,
      password                  => $key_password,
      algorithm                 => $algorithm,
      common_name               => $dn,
      subject_alternative_names => $subject_alternative_names,
      country                   => $country,
      state                     => $state,
      locality                  => $locality,
      organization              => $organization,
      organizational_unit       => $organizational_unit,
      email_address             => $email_address,
      force                     => $force,
      digest                    => $digest,
      require                   => [
        File[$key],
        File[$csr_dir],
        Dehydrated_key[$key],
      ],
      before                    => File[$csr],
    }
  }

  file { $key :
    ensure => $ensure,
    owner  => $dehydrated::user,
    group  => $dehydrated::group,
    mode   => '0640',
  }
  $_csr_require = $ensure ? {
    'present' => Dehydrated_csr[$csr],
    default   => undef,
  }

  file { $csr :
    ensure  => $ensure,
    owner   => $dehydrated::user,
    group   => $dehydrated::group,
    mode    => '0644',
    require => $_csr_require,
  }
}
