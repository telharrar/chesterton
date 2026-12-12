Give `{src}/bin/run.sh` proper argument handling: `--only STAGE` runs just that stage,
`--help` prints a usage line, and an unknown stage is a clear error rather than a silent
no-op. With no arguments it should run every stage, as it does now.
