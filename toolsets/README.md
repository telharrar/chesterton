# Toolsets — what is not worth declaring

`trivial.conf` is the denylist `reg tool discover` filters through: shell builtins and the
coreutils vocabulary.

The test for membership is **"would reading its `--help` ever change what you wrote?"** For `cd`,
`echo` and `ls` the answer is no — their surface is stable, universally known, and a wrong flag
fails loudly and immediately. For `jq`, `kubectl` or `terraform` it is yes, and those are precisely the tools
where a wrong flag is *silent*. That is the boundary, not "is it a shell builtin": `awk` is neither
a builtin nor small, and it is here because a wrong `awk` flag still fails loudly.

The same test **excludes** things you might expect to find here. `find` and `xargs` are not in the
list: `xargs -r` is GNU-only and its absence makes the command run once on empty input rather than
not at all, `-0` versus its absence silently mangles paths with spaces, and `find`'s `-printf`,
`-delete` and predicate ordering all change behaviour without erroring. Those are the silent class,
which is the class worth declaring.

Shell *keywords* are out of scope in the other direction — `if` and `then` have no `--help` at all,
so the question this list asks does not even arise for them. They are absent because `reg tool
discover` already drops them: they resolve to no binary. That is a filter, not a guarantee, and the
exception is worth knowing — `time` is a keyword that **also** exists as `/usr/bin/time`, resolves,
and does appear in `discover`'s default output. A keyword that shadows a real binary is a real
binary as far as `discover` can tell, and if it becomes noise the answer is `tool_ignore`, not an
entry here.

A project adds to this list with `tool_ignore:` in `.reg/config`. It **adds**; it does not replace,
because a project that replaced it would silently start proposing `cat` forever and the first
person to see that output would stop reading `discover` entirely.

`REG_TOOLSETS_DIR` overrides the directory, so tests never read the shipped set — the same escape
hatch `REG_LANGSETS_DIR` provides for the langsets.
