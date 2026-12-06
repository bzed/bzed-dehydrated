# A string that has the form of an email address, for example `admin@example.com`.
type Dehydrated::Email = Pattern[/^(?i:[A-Z0-9_%+"-]+[A-Z0-9._%+"-]+@[A-Z0-9.-]+\.[A-Z]{2,})$/]
