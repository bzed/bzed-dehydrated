# The URL of the dehydrated Git repository.
# Use an SSH URL, an HTTP URL, or an absolute path.
type Dehydrated::GitUrl = Variant[Dehydrated::GitSSHUrl, Stdlib::HTTPUrl, Stdlib::Absolutepath]
