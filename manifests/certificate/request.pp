# Creates the exported resource with the data of one certificate request.
#
# The dehydrated host collects these resources from PuppetDB. They carry the CSR
# and the configuration that dehydrated needs to request the certificate.
#
# @summary Creates the exported request resource for a CSR.
#
# @param request_fqdn
#   The FQDN of the host that requests the certificate.
#
# @param dn
#   The distinguished name of the request.
#
# @param config
#   Hash with the dehydrated configuration of the request.
#
# @param dehydrated_host
#   The host that runs dehydrated.
#
# @example
#   dehydrated::certificate::request { 'namevar':
#       request_fqdn    => 'foo.bar.example.com',
#       dn              => 'domain.bar.example.com',
#       config          => {},
#       dehydrated_host => 'host.that.runs.dehydrated',
#   }
#
# @note Do not declare this defined type. The module exports it and the
#   dehydrated host collects it from PuppetDB.
#
# @api private
#
define dehydrated::certificate::request (
  Stdlib::Fqdn $request_fqdn,
  Dehydrated::DN $dn,
  Hash $config,
  Stdlib::Fqdn $dehydrated_host,
) {
  fail(
    'Do not instantiate this define, its only used to create exported ressources, collected from puppetdb'
  )
}
