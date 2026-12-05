# Create dh params files as necessary.
#
# @summary Create the DH params file.
#
# @param dn
# DN for the certificate
#
# @param dh_param_size
# Size of the DH params. Values below 2048 (e.g. from facts written by
# older module versions) are raised to 2048.
#
# @param base_filename
# Filename of the DH file without .dh
#
# @param ensure
# present or absent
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
