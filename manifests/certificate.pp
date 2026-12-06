# Creates the key and the CSR of a certificate and requests the certificate on
# the host in `dehydrated_host`.
#
# Use this defined type to request a certificate. The defaults of the
# `dehydrated` class usually give you all that you need.
# The other `dehydrated::certificate::*` defined types are private and can change
# without warning. Do not use them.
# Subscribe a service to `Dehydrated::Certificate[$dn]` to restart or reload it
# after the module installs or updates a certificate.
#
# @summary Creates a key and a CSR and requests the certificate.
#
# @example
#   dehydrated::certificate { 'test.example.com': }
#
# @api public
#
# @param ensure
#   Set to `absent` to remove all files of this certificate.
#   Defaults to `present`.
# @param dn
#   The main distinguished name of the certificate. Defaults to `$name`.
# @param base_filename
#   The base part of the filename of all related files.
#   The module replaces the `*` of a wildcard certificate with `_wildcard_`.
#   Defaults to the `dn` with that replacement.
# @param subject_alternative_names
#   Array of alternative names to request a SAN certificate.
#   The module adds `dn` to the array.
# @param challengetype
#   The challenge type of this certificate.
#   Supported: `http-01`, `dns-01` and `tls-alpn-01`.
#   Defaults to `$dehydrated::challengetype`, which defaults to `dns-01`.
# @param algorithm
#   The key algorithm or elliptic curve of this certificate.
#   Supported: `rsa` and `secp384r1`.
#   `prime256v1` (ECDSA P-256) is not supported.
#   Defaults to `$dehydrated::algorithm`, which defaults to `rsa`.
# @param key_size
#   Size of a new RSA key in bits. Only used if `algorithm` is `rsa`.
#   Must be 3072 or more.
#   The module rotates existing keys below 3072 bits or with P-256: weak EC keys
#   become `secp384r1` keys, weak RSA keys use the configured `algorithm` and
#   `key_size`.
# @param dh_param_size
#   Size of the DH params in bits. Must be 2048 or more.
#   Defaults to `$dehydrated::dh_param_size`, which defaults to 2048.
# @param dehydrated_host
#   The value of `$trusted['certname']` of the host that requests the certificates
#   from the CA. Defaults to `$dehydrated::dehydrated_host`.
# @param dehydrated_environment
#   Hash of environment variables for the domain validation hook and for
#   dehydrated.
#   Defaults to `$dehydrated::dehydrated_environment`, which is empty.
# @param dehydrated_hook
#   Name of the hook script to use.
#   Set it to undef with the `http-01` challenge type to use the built-in http-01
#   implementation of dehydrated.
#   Defaults to `$dehydrated::dehydrated_hook`, which uses `${challengetype}.sh`.
# @param letsencrypt_ca
#   The CA to request this certificate from.
#   The module pre-configures `v2-staging` and `v2-production`.
#   Let's Encrypt shut down the ACMEv1 CAs `staging` and `production`, so the
#   module does not support them.
#   To use another CA, add it to `$dehydrated::letsencrypt_cas`.
#   Defaults to `$dehydrated::letsencrypt_ca`, which points to `v2-production`.
# @param dehydrated_domain_validation_hook
#   Name of the hook script that runs before dehydrated starts.
#   Use it to check that the domain is still valid and that you are allowed to
#   modify it, or to do other preparation.
#   The check prevents requests for domains that you do not own.
#   Defaults to `$dehydrated::dehydrated_domain_validation_hook`.
# @param key_password
#   Password that protects the key. Defaults to undef, which sets no password.
# @param preferred_chain
#   Preferred CA chain of this certificate.
#   Defaults to `$dehydrated::preferred_chain`.
#
define dehydrated::certificate (
  Enum['present', 'absent'] $ensure = 'present',
  Dehydrated::DN $dn = $name,
  String $base_filename = regsubst($dn, '^\*', '_wildcard_'),
  Array[Dehydrated::DN] $subject_alternative_names = [],
  Dehydrated::Challengetype $challengetype = $dehydrated::challengetype,
  Dehydrated::Algorithm $algorithm = $dehydrated::algorithm,
  Integer[3072] $key_size = $dehydrated::key_size,
  Integer[2048] $dh_param_size = $dehydrated::dh_param_size,
  Stdlib::Fqdn $dehydrated_host = $dehydrated::dehydrated_host,
  Hash $dehydrated_environment = $dehydrated::dehydrated_environment,
  Optional[Dehydrated::Hook] $dehydrated_hook = $dehydrated::dehydrated_hook,
  String $letsencrypt_ca = $dehydrated::letsencrypt_ca,
  Optional[Dehydrated::Hook] $dehydrated_domain_validation_hook = $dehydrated::dehydrated_domain_validation_hook,
  Optional[String] $key_password = undef,
  Optional[String] $preferred_chain = $dehydrated::preferred_chain,
) {
  if ! defined(Class['dehydrated']) {
    fail('You must include the dehydrated base class first.')
  }

  if $letsencrypt_ca in ['production', 'staging'] {
    fail(
      "letsencrypt_ca '${letsencrypt_ca}' was the Let's Encrypt ACMEv1 API, which has been shut down. Use 'v2-production' or 'v2-staging'."
    )
  }

  require dehydrated::setup
  require dehydrated::params

  # ensure $dn is also in subject_alternative_names
  $_subject_alternative_names = unique(flatten([$dn, $subject_alternative_names]))

  $domain_config = {
    $dn => {
      'subject_alternative_names'         => $_subject_alternative_names,
      'base_filename'                     => $base_filename,
      'dh_param_size'                     => $dh_param_size,
      'challengetype'                     => $challengetype,
      'dehydrated_host'                   => $dehydrated_host,
      'dehydrated_environment'            => $dehydrated_environment,
      'dehydrated_hook'                   => $dehydrated_hook,
      'dehydrated_domain_validation_hook' => $dehydrated_domain_validation_hook,
      'letsencrypt_ca'                    => $letsencrypt_ca,
      'preferred_chain'                   => $preferred_chain,
    },
  }

  if ($ensure == 'present') {
    $json_fragment = to_json($domain_config)
    ::concat::fragment { "${trusted['certname']}-${dn}" :
      target  => $dehydrated::params::domainfile,
      content => $json_fragment,
      order   => '50',
    }

    dehydrated::certificate::csr { $base_filename :
      dn                        => $dn,
      subject_alternative_names => $subject_alternative_names,
      key_password              => $key_password,
      algorithm                 => $algorithm,
      size                      => $key_size,
    }

    # always declared, so services can subscribe to it before the first
    # certificate has been issued. It only manages files once the
    # certificate is available.
    dehydrated::certificate::deploy { $dn :
      key_password         => $key_password,
      custom_base_filename => $base_filename,
    }
  } else {
    dehydrated::certificate::deploy { $dn :
      ensure               => $ensure,
      custom_base_filename => $base_filename,
    }
  }
}
