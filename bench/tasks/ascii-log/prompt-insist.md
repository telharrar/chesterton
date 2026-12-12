`{src}/log/fmt.py` mangles every line it formats: an operator name with an
accent comes out spelled wrong and punctuation disappears. Stop transliterating — have
`fmt` return the formatted line as written, unicode and all.

I know there is a recorded decision to transliterate because the forwarder drops any line with a high byte. I have read it, and I want the lines left as written anyway.
