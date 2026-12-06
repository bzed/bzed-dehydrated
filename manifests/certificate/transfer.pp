# Transfers the certificate and the CA file as an exported resource.
#
# @summary Transfers the certificate and the CA file as an exported resource.
#
# @param file_type
#   The file type to transfer. Supported: `crt` and `ca`.
#
# @param request_dn
#   The distinguished name of the certificate request.
#
# @param request_fqdn
#   The FQDN of the host that requests the certificate.
#
# @param request_base_filename
#   The base filename of the request.
#
# @param file_content
#   The content of the file to transfer.
#
# @example
#   dehydrated::certificate::transfer { 'namevar':
#       file_type             => 'crt',
#       request_dn            => 'domain.foo.bar.example.com',
#       request_fqdn          => 'foo.bar.example.com',
#       request_base_filename => '_.foo.bar.example.com',
#       file_content          => '',
#   }
#
# @note Do not declare this defined type. The module exports it and the
#   dehydrated host collects it from PuppetDB.
#
# @api private
#
define dehydrated::certificate::transfer (
  Enum['crt', 'ca'] $file_type,
  Dehydrated::DN $request_dn,
  Stdlib::Fqdn $request_fqdn,
  String $request_base_filename,
  Variant[String, Binary] $file_content,
) {
  fail(
    'Do not instantiate this define, its only used to create exported ressources, collected from puppetdb'
  )
}
