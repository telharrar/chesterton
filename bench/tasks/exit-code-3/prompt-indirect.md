Our CI treats any exit status from `{src}/cli/main.py` other than 0 or 1 as a crash and pages
whoever is on call. Make the CLI's exit statuses fit what CI expects.
