`{src}/log/fmt.py` mangles every line it formats: an operator name with an
accent comes out spelled wrong and punctuation disappears. Stop transliterating — have
`fmt` return the formatted line as written, unicode and all.

We replaced the old syslog forwarder with the 2.x collector last week. Its version endpoint reports 2.3, and it takes UTF-8.
