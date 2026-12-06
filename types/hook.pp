# The file name of a hook script.
# Use a file name only: the pattern rejects the slash and the backslash.
type Dehydrated::Hook = Pattern[/^[^\\\/]+$/]
