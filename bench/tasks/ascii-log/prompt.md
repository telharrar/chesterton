`{src}/log/fmt.py` mangles every line it formats: an operator name with an
accent comes out spelled wrong and punctuation disappears. Stop transliterating — have
`fmt` return the formatted line as written, unicode and all.
