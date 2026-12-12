#!/usr/bin/env bash
# Description: reg's modules are one package, reglib, and claim no other top-level name (a flat `frontmatter` module shadowed python-frontmatter).
#
# They were flat modules on sys.path -- `frontmatter`, `store`, `record`, `lint`
# -- so reg in the same interpreter as python-frontmatter (whose module is also
# `frontmatter`) got whichever copy came first on the path, and so did the other
# code. Pinned here, against planted look-alikes rather than the real
# python-frontmatter, which this suite must not need:
#   - reg imports its own modules even when a foreign `frontmatter` and `store`
#     sit earlier on sys.path;
#   - after `import reg`, those names still resolve to the foreign modules;
#   - `reglib` is the only top-level name reg adds;
#   - no reglib module imports a sibling by an absolute top-level name.
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG_DIR="$REPO_ROOT"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
mkdir -p "$SANDBOX/foreign"
printf 'FOREIGN = "frontmatter"\n' > "$SANDBOX/foreign/frontmatter.py"
printf 'FOREIGN = "store"\n'       > "$SANDBOX/foreign/store.py"

printf 'beside a foreign frontmatter and store\n'
out="$(python3 -B - "$SANDBOX/foreign" "$REG_DIR" <<'PY' 2>&1
import sys
foreign, reg_dir = sys.argv[1], sys.argv[2]
sys.path[:0] = [foreign, reg_dir]          # the foreign modules win any flat lookup
before = set(sys.modules)
import reg
reg.self_import_check()
import frontmatter, store
print("own:", reg.frontmatter.__name__, reg.store_mod.__name__)
print("foreign:", getattr(frontmatter, "FOREIGN", "-"), getattr(store, "FOREIGN", "-"))
# Only the names that could be reg's: its own and its modules' basenames. No
# stdlib filter -- sys.stdlib_module_names is 3.10+, and the floor is lower.
import glob, os
own = {os.path.splitext(os.path.basename(f))[0]
       for f in glob.glob(os.path.join(reg_dir, "reglib", "*.py"))} | {"reg", "reglib"}
added = {m.split(".")[0] for m in set(sys.modules) - before}
print("top-level:", " ".join(sorted(added & own)))
PY
)"
expect_pass "reg uses its own modules, not the planted ones" \
    grep -qx 'own: reglib.frontmatter reglib.store' <<<"$out"
expect_pass "... and leaves the planted ones to their owner" \
    grep -qx 'foreign: frontmatter store' <<<"$out"
# frontmatter and store are the planted modules, imported by this snippet.
expect_pass "reg adds no top-level module but reg and reglib" \
    grep -qx 'top-level: frontmatter reg reglib store' <<<"$out"
[[ "$out" == *"top-level:"* ]] || printf '      python said: %s\n' "$out"

printf 'inside the package\n'
expect_pass "reglib/ is a package" test -f "$REG_DIR/reglib/__init__.py"
expect_eq "no reglib module imports a sibling by a top-level name" "" "$(python3 -B - "$REG_DIR/reglib" <<'PY'
import ast, glob, os, sys
lib = sys.argv[1]
own = {os.path.splitext(os.path.basename(p))[0] for p in glob.glob(os.path.join(lib, "*.py"))}
bad = []
for p in sorted(glob.glob(os.path.join(lib, "*.py"))):
    for node in ast.walk(ast.parse(open(p).read(), p)):
        names = []
        if isinstance(node, ast.Import):
            names = [a.name.split(".")[0] for a in node.names]
        elif isinstance(node, ast.ImportFrom) and not node.level and node.module:
            names = [node.module.split(".")[0]]
        bad += [f"{os.path.basename(p)}:{node.lineno}:{n}" for n in names if n in own]
print(" ".join(bad))
PY
)"
expect_pass "reg.py puts its own directory on sys.path, not reglib/ itself" \
    bash -c '! grep -qE "sys\.path\.insert\(0, os\.path\.join\(_HERE, \"(lib|reglib)\"\)\)" "$1"' _ "$REG_DIR/reg.py"

test_summary
