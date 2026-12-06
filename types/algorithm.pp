# The key algorithms that this module supports.
# The value `prime256v1` (ECDSA P-256) is not accepted. See CHANGELOG.md.
type Dehydrated::Algorithm = Pattern[/^(rsa|secp384r1)$/]
