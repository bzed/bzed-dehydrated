# Creates the DH params file of a certificate.
#
# @summary Creates the DH params file of a certificate.
#
# @param dn
#   The distinguished name of the certificate.
#
# @param dh_param_size
#   Size of the DH params in bits. The module raises values below 2048, for
#   example values from facts of older module versions, to 2048.
#
# @param base_filename
#   The filename of the DH file without `.dh`. Defaults to `$name`.
#
# @param ensure
#   Set to `absent` to remove the DH file. Defaults to `present`.
#
# @example
#   dehydrated::certificate::dh { 'test.example.com':
#     dh_param_size => 2048,
#     base_filename => 'test.example.com',
#   }
#
# @api private
#
define dehydrated::certificate::dh (
  Dehydrated::DN $dn,
  Integer $dh_param_size,
  String $base_filename = $name,
  Enum['present', 'absent'] $ensure = 'present',
) {
  if ! defined(Class['dehydrated']) {
    fail('You must include the dehydrated base class first.')
  }

  require dehydrated::setup

  $crt_dir  = $dehydrated::crt_dir
  $dh  = "${crt_dir}/${base_filename}.dh"

  dehydrated_dhparam { $dh :
    ensure => present,
    size   => max($dh_param_size, 2048),
  }

  file { $dh:
    ensure  => $ensure,
    owner   => $dehydrated::user,
    group   => $dehydrated::group,
    mode    => '0644',
    require => Dehydrated_dhparam[$dh],
  }
}
