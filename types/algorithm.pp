# Key algorithms supported by this module.
# prime256v1 (ECDSA P-256) is not accepted anymore, see CHANGELOG.md.
type Dehydrated::Algorithm = Pattern[/^(rsa|secp384r1)$/]
