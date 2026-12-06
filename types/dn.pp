# A domain name to request a certificate for.
# Use a fully qualified domain name, or a wildcard name such as `*.example.com`.
type Dehydrated::DN = Variant[Stdlib::Fqdn, Dehydrated::WildcardDN]
