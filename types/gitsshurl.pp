# An SSH URL for Git, for example `git@github.com:dehydrated-io/dehydrated.git`.
type Dehydrated::GitSSHUrl = Pattern[/(?i:^(ssh:\/\/([^\/@]+@)?[^\/]+\/.*|([^@:]+@)?[^:]+:.*))/]
