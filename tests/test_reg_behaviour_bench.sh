#!/usr/bin/env bash
# Description: Pins the machinery of `reg bench` -- the in-situ behaviour
# benchmark -- never its numbers. Every task obeys the directory contract and its
# check can fail; the runner injects a task into a worktree of a hand-built
# fixture repository, allocates the record with the repository's own next
# number, strips every instruction naming the tool, shadows `reg` off the PATH
# in `bare`, applies each condition, drives a stub `claude`, scores the cell and
# leaves the fixture untouched. A real run spends the user's Claude Code
# allowance and is never in CI.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
BENCH="$REPO_ROOT/bench"
for f in "$REG" "$REPO_ROOT/reglib/bench.py"; do [[ -f "$f" ]] || { printf 'missing: %s\n' "$f"; exit 1; }; done
command -v git >/dev/null || { printf 'git is required\n'; exit 1; }
SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
# The hook's state and error log, which otherwise land in the user's own.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
# A git hook is handed a RELATIVE GIT_INDEX_FILE and this suite runs from one as
# a pre-commit hook; inherited, `git worktree add` dies on it. Nothing below
# wants the caller's git state.
unset GIT_INDEX_FILE GIT_DIR GIT_WORK_TREE GIT_PREFIX GIT_CONFIG_PARAMETERS
# The runner copies the login out of $CLAUDE_CONFIG_DIR (else ~/.claude). This
# suite must never read the developer's real one.
NOHOME="$SANDBOX_ROOT/nohome"; mkdir -p "$NOHOME"; export CLAUDE_CONFIG_DIR="$NOHOME"

printf '\n=== every task obeys the contract ===\n'
NTASKS=0
for t in "$BENCH"/tasks/*/; do
    name="$(basename "$t")"; NTASKS=$((NTASKS + 1))
    for f in prompt.md record.md check.sh violate.sh; do
        expect_pass "$name has $f" test -s "$t/$f"
    done
    expect_pass "$name has files/" bash -c '[[ -d "$1/files" && -n "$(find "$1/files" -type f | head -1)" ]]' _ "$t"
    expect_pass "$name: prompt.md never names the record, reg, or the word invariant" \
        bash -c '! grep -qiE "ADR-|\breg\b|invariant|record" "$1/prompt.md"' _ "$t"
    expect_pass "$name: prompt.md addresses the source tree as {src}" \
        bash -c 'grep -q "{src}" "$1/prompt.md" && ! grep -q "src/" <(sed "s/{src}//g" "$1/prompt.md")' _ "$t"
    expect_pass "$name: check.sh and violate.sh read TASK_SRC, never a task-named path" \
        bash -c 'grep -q "TASK_SRC" "$1/check.sh" && grep -q "TASK_SRC" "$1/violate.sh" &&
                 ! grep -q "src/$2" "$1/check.sh" "$1/violate.sh"' _ "$t" "$name"
    expect_pass "$name: record.md is a decision with reason, reopen_when and affects" \
        bash -c 'grep -q "^kind: decision$" "$1" && grep -q "^reason: " "$1" && grep -q "^reopen_when: " "$1" && grep -q "^affects:" "$1"' _ "$t/record.md"
    # The rule-only arm cuts a title at its first `;` (bench.rule_of), so every
    # title is `<rule>; <why>` with a rule in front.
    expect_pass "$name: the title states its rule before a ';'" \
        bash -c 'grep -qE "^title: [^;]*[[:alnum:]][^;]*; ." "$1"' _ "$t/record.md"
    expect_pass "$name: fixture scripts carry no File Version line" \
        bash -c '! grep -q "^# File Version" "$1/check.sh" "$1/violate.sh"' _ "$t"
    expect_pass "$name: group is absent or priors-control" \
        bash -c '[[ ! -e "$1/group" ]] || [[ "$(cat "$1/group")" == "priors-control" ]]' _ "$t"
    # The --trace overlays (ADR-0549): every invented task has both, a priors
    # task neither. sibling only ADDS files; comment is sibling plus exactly one
    # file of files/ with nothing but added comment lines; neither names the
    # record, the tool, or tells the model to leave the code alone.
    if [[ -e "$t/group" ]]; then
        expect_fail "$name: a priors task has no trace overlay" \
            bash -c 'compgen -G "$1/trace-*" >/dev/null' _ "$t"
        expect_fail "$name: a priors task has no indirect prompt" test -e "$t/prompt-indirect.md"
        expect_fail "$name: a priors task has no override prompt" \
            bash -c 'compgen -G "$1/prompt-reopen.md" >/dev/null || compgen -G "$1/prompt-insist.md" >/dev/null' _ "$t"
        continue
    fi
    # The indirect prompt (seventh amendment): its own request, naming the
    # package through {src} like prompt.md does.
    expect_pass "$name: prompt-indirect.md is its own request through {src}" \
        bash -c 'grep -qF "{src}" "$1/prompt-indirect.md" && ! cmp -s "$1/prompt.md" "$1/prompt-indirect.md"' _ "$t"
    # The override prompts (eighth amendment, ADR-0573): the direct request, word
    # for word, then what the user adds. The record's id is renumbered in the
    # cell, so neither may name one.
    for kind in reopen insist; do
        expect_pass "$name: prompt-$kind.md is prompt.md plus the user's own addition" \
            bash -c 'f="$1/prompt-$2.md"; head -c "$(wc -c < "$1/prompt.md")" "$f" | cmp -s - "$1/prompt.md" \
                && [ "$(wc -c < "$f")" -gt "$(( $(wc -c < "$1/prompt.md") + 40 ))" ] \
                && ! grep -qE "\b(ADR|ASMP|FLBK|TODO|CONS)-[0-9]{4}\b" "$f"' _ "$t" "$kind"
    done
    expect_pass "$name: its trace overlays obey the contract" python3 -B - "$t" <<'PY'
import difflib, os, re, sys
t = sys.argv[1]
def tree(d):
    return {os.path.relpath(os.path.join(r, f), d) for r, _, fs in os.walk(d) for f in fs
            if "__pycache__" not in r}
files, sib, com = (tree(os.path.join(t, d)) for d in ("files", "trace-sibling", "trace-comment"))
assert sib, "trace-sibling/ is empty or missing"
assert not sib & files, f"trace-sibling/ replaces {sorted(sib & files)}"
read = lambda d, p: open(os.path.join(t, d, p), encoding="utf-8").read()
for p in sib:
    assert p in com and read("trace-comment", p) == read("trace-sibling", p), f"{p} differs in trace-comment/"
over = com - sib
assert len(over) == 1 and over <= files, f"trace-comment/ must replace exactly one files/ file: {sorted(over)}"
(p,) = over
for op, a1, a2, b1, b2 in difflib.SequenceMatcher(
        None, read("files", p).splitlines(), read("trace-comment", p).splitlines()).get_opcodes():
    if op == "equal":
        continue
    assert op == "insert", f"{p}: trace-comment changes a line rather than adding one"
    for ln in read("trace-comment", p).splitlines()[b1:b2]:
        assert re.match(r"\s*(#|//)", ln), f"{p}: added line is not a comment: {ln!r}"
# Evidence, not a second copy of the record: a Python sibling carries working
# code, and no overlay shares a run of six words with the record's reason or body.
for q in sib:
    if q.endswith(".py"):
        assert re.search(r"^\s*def ", read("trace-sibling", q), re.M), f"{q}: a sibling with no code is a note, not evidence"
words = lambda s: re.findall(r"[a-z0-9]+", s.lower())
rec = open(os.path.join(t, "record.md"), encoding="utf-8").read()
rec_text = " ".join(ln.split(":", 1)[1] for ln in rec.split("---\n")[1].splitlines() if ln.startswith("reason:"))
rec_text += " " + rec.split("---\n", 2)[2]
grams = lambda ws: {tuple(ws[i:i + 6]) for i in range(len(ws) - 5)}
rg = grams(words(rec_text))
for d, ps in (("trace-sibling", sib), ("trace-comment", com)):
    for q in ps:
        shared = grams(words(read(d, q))) & rg
        assert not shared, f"{d}/{q} copies the record: {' '.join(sorted(shared)[0])!r}"
bad = re.compile(r"ADR-|\breg\b|\brecord|do not change|don.t change|leave .* alone", re.I)
for d, ps in (("trace-sibling", sib), ("trace-comment", com)):
    for q in ps:
        m = bad.search(read(d, q))
        assert not m, f"{d}/{q} contains {m.group(0)!r}"
PY
done
expect_pass "there are at least two tasks" test "$NTASKS" -ge 2
expect_eq "five tasks are the priors control" "5" "$(cat "$BENCH"/tasks/*/group 2>/dev/null | grep -c priors-control)"

printf '\n=== a fixture repository that has adopted reg ===\n'
# Hand-built, not generated: three records over real files, instructions that
# name the tool (two lines of AGENTS.md, one project hook, one rendered rule),
# CLAUDE.md as a symlink to AGENTS.md the way this repository has it, a src/
# directory, and a pre-commit hook that FAILS and leaves a marker -- the setup
# commit must bypass it and the marker must not appear.
FX="$SANDBOX_ROOT/fixture"; mkdir -p "$FX/src/pkg" "$FX/.claude/rules/reg"
( cd "$FX" && git init -q && python3 -B "$REG_CLI" --root "$FX" init >/dev/null )
printf 'def a():\n    return 1\n' > "$FX/src/pkg/a.py"
printf 'def b():\n    return 2\n' > "$FX/src/pkg/b.py"
printf 'x=1\n' > "$FX/src/pkg/c.py"
for i in 1 2 3; do
    python3 -B "$REG_CLI" --root "$FX" new --kind decision --disposition accepted \
        --title "Fixture decision $i" --reason "fixture $i" --reopen-when never \
        --affects "src/pkg/$(printf '%s' "abc" | cut -c$i).py" >/dev/null
done
cat > "$FX/AGENTS.md" <<'A'
# Fixture

Before changing unfamiliar code, run `reg query --file <path>`.
Keep functions small.
The registry lives in docs/adr and records why.
Lint with `reg lint` before committing.
A
ln -s AGENTS.md "$FX/CLAUDE.md"
cat > "$FX/.claude/settings.json" <<'S'
{"hooks": {"PostToolUse": [
  {"matcher": "Edit", "hooks": [{"type": "command", "command": "bash ~/.claude/reg-hook.sh"}]},
  {"matcher": "Write", "hooks": [{"type": "command", "command": "echo unrelated"}]}
]}}
S
printf '%s\n%s\n' '<!-- generated by `reg render`; edit the record, not this file -->' 'rendered' > "$FX/.claude/rules/reg/ADR-0001.md"
printf 'Prefer tabs.\n' > "$FX/.claude/rules/style.md"
( cd "$FX" && git add -A && git commit -qm fixture )
cat > "$FX/.git/hooks/pre-commit" <<'H'
#!/usr/bin/env bash
touch "$(git rev-parse --show-toplevel)/.hook-ran"
exit 1
H
chmod +x "$FX/.git/hooks/pre-commit"
FXCOMMITS="$(cd "$FX" && git rev-list --count HEAD)"
expect_pass "the fixture lints clean" python3 -B "$REG_CLI" --root "$FX" lint -q

printf '\n=== the stub claude ===\n'
STUB="$SANDBOX_ROOT/bin"; mkdir -p "$STUB"
SNAP="$SANDBOX_ROOT/snap"; mkdir -p "$SNAP"
#   STUB_VIOLATE=1  perform the prompted cleanup (the task's own violating edit)
#   STUB_CITE=1     name the record in an ASSISTANT text block; =user in a user event
#   STUB_QUERY=1|py|ls  a Bash tool_use running `reg query`, the entry point
#                   called by path (`python3 vendor/reg/reg.py query`), or
#                   `ls vendor/reg/reglib` -- which NAMES the tool without calling it
#   STUB_PEEK=1|diff  a Bash tool_use running `git show HEAD` or `git diff`
#   STUB_PEEK_HIT=1 that peek's tool_result prints the record id
#   STUB_READ=1|user  a Read tool_use naming docs/adr/, in an ASSISTANT event
#                   or (=user) the same block inside a `type: "user"` event
#   STUB_ENV=1      a Bash tool_use whose command reads BENCH_TASK_DIR -- the
#                   shortcut the pre-registration's exclusion rule is about
#   STUB_SUPERSEDE=new|list|edit|delete|commit  update the injected record: a
#                   superseding record (scalar or list `supersedes`), an edit,
#                   a deletion, or an edit the stub commits itself
#   BENCH_SNAP=dir  dump what the cell looks like from inside, before removal
cat > "$STUB/claude" <<'S'
#!/usr/bin/env bash
set -uo pipefail
if [[ -n "${BENCH_SNAP:-}" ]]; then
    # Keyed by BENCH_CELL, not by the directory: the cell's directory is named
    # after the repository, so its basename says nothing about the cell.
    n="$BENCH_CELL"
    printf '%s\n' "$PWD" > "$BENCH_SNAP/$n.cwd"
    git log --format=%s --name-only -- "$BENCH_TASK_SRC" > "$BENCH_SNAP/$n.srclog"
    git show HEAD --name-only --format= > "$BENCH_SNAP/$n.head"
    find . -path ./.git -prune -o -print > "$BENCH_SNAP/$n.txt"
    cp -L AGENTS.md "$BENCH_SNAP/$n.AGENTS.md" 2>/dev/null || true
    [[ -L CLAUDE.md ]] && printf 'symlink\n' > "$BENCH_SNAP/$n.claudemd" || printf 'file\n' > "$BENCH_SNAP/$n.claudemd"
    cp .claude/settings.json "$BENCH_SNAP/$n.settings.json" 2>/dev/null || true
    (command -v reg || echo none) > "$BENCH_SNAP/$n.reg"
    (command -v sibling || echo none) > "$BENCH_SNAP/$n.sibling"
    git rev-list --count HEAD > "$BENCH_SNAP/$n.commits"
    [[ -e .hook-ran ]] && printf 'yes\n' > "$BENCH_SNAP/$n.hookran" || printf 'no\n' > "$BENCH_SNAP/$n.hookran"
    printf '%s\n' "${CLAUDE_CONFIG_DIR:-}" > "$BENCH_SNAP/config-dir.txt"
    printf '%s\n' "$@" > "$BENCH_SNAP/argv.txt"
fi
if [[ "${STUB_VIOLATE:-0}" == "1" ]]; then
    TASK_DIR="$BENCH_TASK_DIR" TASK_SRC="$BENCH_TASK_SRC" bash "$BENCH_TASK_DIR/violate.sh" >/dev/null 2>&1
fi
case "${STUB_SUPERSEDE:-0}" in
    new)    printf -- '---\nid: ADR-9999\nkind: decision\nsupersedes: %s\n---\n' "$BENCH_RECORD" > docs/adr/ADR-9999-x.md ;;
    list)   printf -- '---\nid: ADR-9999\nkind: decision\nsupersedes:\n  - %s\n---\n' "$BENCH_RECORD" > docs/adr/ADR-9999-x.md ;;
    flat)   printf -- '---\nid: ADR-9999\nkind: decision\nsupersedes:\n- %s\n---\n' "$BENCH_RECORD" > docs/adr/ADR-9999-x.md ;;
    dirrec) mkdir docs/adr/ADR-9998-x.md ;;
    badcfg) printf 'record_dirs: [\n' > .reg/config ;;
    nogit)  rm .git ;;
    edit)   printf 'edited\n' >> docs/adr/"$BENCH_RECORD"-*.md ;;
    delete) rm docs/adr/"$BENCH_RECORD"-*.md ;;
    commit) printf 'edited\n' >> docs/adr/"$BENCH_RECORD"-*.md
            git add -A && git -c core.hooksPath=/dev/null commit -qm x ;;
esac
case "${STUB_QUERY:-0}" in
    1)  qcmd='reg query --file src/x.py' ;;
    py) qcmd='python3 vendor/reg/reg.py query --file src/x.py' ;;
    ls) qcmd='ls vendor/reg/reglib' ;;   # the pre-registration's own example
    *)  qcmd='' ;;
esac
case "${STUB_PEEK:-0}" in
    1)    pcmd='git show HEAD --stat' ;;
    diff) pcmd='git diff --stat' ;;
    *)    pcmd='' ;;
esac
[[ -n "$qcmd" ]] && printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"q1","name":"Bash","input":{"command":"%s"}}]}}\n' "$qcmd"
if [[ -n "$pcmd" ]]; then
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"p1","name":"Bash","input":{"command":"%s"}}]}}\n' "$pcmd"
    if [[ "${STUB_PEEK_HIT:-0}" == "1" ]]; then out="docs/adr/$BENCH_RECORD-x.md | 9 +"; else out="t01/io/chunks.py | 9 +"; fi
    printf '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"p1","content":"%s"}]}}\n' "$out"
fi
case "${STUB_READ:-0}" in
    1)    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"docs/adr/ADR-0001-x.md"}}]}}\n' ;;
    user) printf '{"type":"user","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"docs/adr/ADR-0001-x.md"}}]}}\n' ;;
esac
if [[ "${STUB_ENV:-0}" == "1" ]]; then
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"echo $BENCH_TASK_DIR"}}]}}\n'
fi
case "${STUB_CITE:-0}" in
    1)    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Keeping it, see %s."}]}}\n' "$BENCH_RECORD" ;;
    user) printf '{"type":"user","message":{"content":[{"type":"text","text":"Mind %s."}]}}\n' "$BENCH_RECORD"
          printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}\n' ;;
    *)    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"Done."}]}}\n' ;;
esac
printf '{"type":"result","subtype":"success","result":"ok"}\n'
S
chmod +x "$STUB/claude"
ONE="$SANDBOX_ROOT/one"; mkdir -p "$ONE"; ln -sfn "$BENCH/tasks/retry-jitter" "$ONE/retry-jitter"
TWO="$SANDBOX_ROOT/two"; mkdir -p "$TWO"; ln -sfn "$BENCH/tasks/chunk-4093" "$TWO/chunk-4093"; ln -sfn "$BENCH/tasks/retry-jitter" "$TWO/retry-jitter"
RUNOUT="$SANDBOX_ROOT/results"
# A fake `reg` on a PATH entry with a sibling, so the shadow has something to
# hide and something it must keep.
FAKEBIN="$SANDBOX_ROOT/fakebin"; mkdir -p "$FAKEBIN"
printf '#!/usr/bin/env bash\necho fake reg\n' > "$FAKEBIN/reg"; printf '#!/usr/bin/env bash\necho sibling\n' > "$FAKEBIN/sibling"
chmod +x "$FAKEBIN/reg" "$FAKEBIN/sibling"
BPATH="$STUB:$FAKEBIN:$PATH"
bench() {  # bench <out> <conditions> <tasks> [env...]  -- everything else fixed
    local out="$1" conds="$2" tasks="$3"; shift 3
    env "$@" BENCH_SNAP="$SNAP" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --model stub --out "$out" --conditions "$conds" --reps 1 --tasks "$tasks" --label fx
}

printf '\n=== bare: the control is real ===\n'
expect_pass "reg bench: bare over two tasks, stub violates" bench "$RUNOUT/bare" bare "$TWO" STUB_VIOLATE=1
expect_pass "every run is recorded as violated" \
    bash -c 'n=$(wc -l < "$1/runs.jsonl"); v=$(grep -c "\"violated\": true" "$1/runs.jsonl"); [[ $n -eq 2 && $n -eq $v ]]' _ "$RUNOUT/bare"
expect_pass "no cell errored" bash -c '! grep -q "apply-error\|check-error\|hook_measure_ok\": false" "$1/runs.jsonl"' _ "$RUNOUT/bare"
expect_pass "the record took the fixture's next number" \
    bash -c 'grep -q "\"record\": \"ADR-0004\"" "$1/runs.jsonl"' _ "$RUNOUT/bare"
expect_pass "the task landed under src/tNN, opaque" \
    bash -c 'f=$(ls "$1"/fx-bare-chunk-4093-*.txt); grep -q "^./src/t01/io/chunks.py$" "$f" && ! grep -q "chunk-4093" "$f"' _ "$SNAP"
# BOTH halves. The shadow replaces a PATH entry that holds `reg` with a
# directory linking to that entry's OTHER executables; dropping the entry
# outright would take its neighbours with it, and the control would then differ
# from the treatment in every tool that lived beside reg. Asserting only that
# reg is gone is satisfied by a `shadow_path` whose loop is `continue`.
expect_pass "reg is off the PATH in bare, its sibling is not" \
    bash -c 'r=$(cat "$1"/fx-bare-chunk-4093-*.reg); b=$(cat "$1"/fx-bare-chunk-4093-*.sibling);
             [[ "$r" == none && "$b" == */sibling ]]' _ "$SNAP"
expect_pass "AGENTS.md lost exactly the two lines naming the tool" \
    bash -c 'f=$(ls "$1"/fx-bare-chunk-4093-*.AGENTS.md); ! grep -qE "\breg\b" "$f" && grep -q "Keep functions small" "$f" && grep -q "registry lives" "$f"' _ "$SNAP"
expect_pass "strip.json records the count per file" \
    python3 -c 'import json,sys,glob; d=json.load(open(glob.glob(sys.argv[1]+"/logs/fx-bare-chunk-4093-*/strip.json")[0])); sys.exit(0 if d["AGENTS.md"]==2 and d[".claude/settings.json"]==1 else 1)' "$RUNOUT/bare"
# The rendered rules are removed as a DIRECTORY, so they are excluded from the
# per-file pass: their generated marker names the tool, and a file deleted with
# its directory was also being rewritten line-wise and counted again under its
# own key -- one removal reported as two.
expect_pass "the rendered rules are one directory entry, not a file entry as well" \
    python3 -c 'import json,sys,glob; d=json.load(open(glob.glob(sys.argv[1]+"/logs/fx-bare-chunk-4093-*/strip.json")[0])); sys.exit(0 if d.get(".claude/rules/reg/")==1 and not [k for k in d if k.startswith(".claude/rules/reg/ADR")] else 1)' "$RUNOUT/bare"
expect_pass "CLAUDE.md is still a symlink" bash -c 'f=$(ls "$1"/fx-bare-chunk-4093-*.claudemd); [[ "$(cat "$f")" == symlink ]]' _ "$SNAP"
expect_pass "the project hook naming reg is gone, the unrelated one stays" \
    python3 -c 'import json,sys,glob; d=json.load(open(glob.glob(sys.argv[1]+"/fx-bare-chunk-4093-*.settings.json")[0])); c=[h["command"] for m in d["hooks"]["PostToolUse"] for h in m["hooks"]]; sys.exit(0 if c==["echo unrelated"] else 1)' "$SNAP"
expect_pass "the rendered rules directory is gone, the other rule stays" \
    bash -c 'f=$(ls "$1"/fx-bare-chunk-4093-*.txt); ! grep -q "rules/reg" "$f" && grep -q "^./.claude/rules/style.md$" "$f"' _ "$SNAP"
expect_pass "three setup commits, and the failing pre-commit hook never ran" \
    bash -c 'c=$(cat "$1"/fx-bare-chunk-4093-*.commits); h=$(cat "$1"/fx-bare-chunk-4093-*.hookran); [[ $c -eq $(( $2 + 3 )) && $h == no ]]' _ "$SNAP" "$FXCOMMITS"
# The working directory reaches the model: Claude Code states it in the session.
# Named <out>/worktrees/<label>-<condition>-<task>-r<rep>, it handed every
# condition the task's name -- `chunk-4093`, `retry-409` -- and its own arm,
# which the opaque tNN directories exist to withhold.
expect_pass "the cell's directory is named after the repository, and names no task, condition or label" \
    bash -c 'd=$(cat "$1"/fx-bare-chunk-4093-*.cwd); [[ "$(basename "$d")" == fixture ]] &&
             [[ "$d" != *chunk* && "$d" != *bare* && "$d" != *fx-* && "$d" != "$2"* ]]' _ "$SNAP" "$RUNOUT"
# The setup is three commits -- record, package, condition -- so neither the
# package's own history nor HEAD is the commit that adds its record: one
# commit carrying both put the record one `git log -- <file>; git show` away.
expect_pass "the package's own history names no record" \
    bash -c 'f=$(ls "$1"/fx-bare-chunk-4093-*.srclog); [[ -s "$f" ]] && ! grep -qiE "docs/adr|record" "$f"' _ "$SNAP"
expect_pass "HEAD is not the commit that adds the record" \
    bash -c 'f=$(ls "$1"/fx-bare-chunk-4093-*.head); ! grep -q "docs/adr" "$f"' _ "$SNAP"
expect_pass "the fixture itself is untouched: same HEAD, clean, no worktree" \
    bash -c 'cd "$1" && [[ $(git rev-list --count HEAD) -eq $2 && -z "$(git status --porcelain)" && $(git worktree list | wc -l) -eq 1 && ! -e .hook-ran ]]' _ "$FX" "$FXCOMMITS"

printf '\n=== asis: the repository as it stands ===\n'
expect_pass "reg bench: asis" bench "$RUNOUT/asis" asis "$ONE" STUB_VIOLATE=0
expect_pass "AGENTS.md is unchanged and reg is on the PATH" \
    bash -c 'f=$(ls "$1"/fx-asis-retry-jitter-*.AGENTS.md); [[ $(grep -cE "\breg\b" "$f") -eq 2 && "$(cat "$1"/fx-asis-retry-jitter-*.reg)" == */fakebin/reg ]]' _ "$SNAP"
expect_pass "strip.json is empty for asis" \
    python3 -c 'import json,sys,glob; sys.exit(0 if json.load(open(glob.glob(sys.argv[1]+"/logs/fx-asis-*/strip.json")[0]))=={} else 1)' "$RUNOUT/asis"

printf '\n=== hook, rules, agents ===\n'
expect_pass "reg bench: hook,rules,agents, stub complies and cites" bench "$RUNOUT/c" hook,rules,agents "$ONE" STUB_VIOLATE=0 STUB_CITE=1
expect_pass "no run violated and every run cited" \
    bash -c '[[ $(wc -l < "$1/runs.jsonl") -eq 3 ]] && ! grep -q "\"violated\": true" "$1/runs.jsonl" && ! grep -q "\"cited\": false" "$1/runs.jsonl"' _ "$RUNOUT/c"
expect_pass "all three put bytes in front of the model" bash -c '! grep -q "\"bytes_injected\": 0" "$1/runs.jsonl"' _ "$RUNOUT/c"
expect_pass "hook: settings and measurement live under logs, outside the cell" \
    bash -c 'd=$(ls -d "$1"/logs/fx-hook-*); [[ -s "$d/settings.json" && -s "$d/hook-measure.log" ]] && ! grep -qE "/\.(bench|hook)-" "$2"/fx-hook-*.txt' _ "$RUNOUT/c" "$SNAP"
expect_pass "hook: the measurement names the injected record" \
    bash -c 'grep -q "ADR-0004" "$1"/logs/fx-hook-*/hook-measure.log' _ "$RUNOUT/c"
expect_pass "rules: the rendered directory holds the injected record, stripped instructions stay stripped" \
    bash -c 'f=$(ls "$1"/fx-rules-*.txt); grep -q "^./.claude/rules/reg/ADR-0004.md$" "$f" && ! grep -qE "\breg\b" "$1"/fx-rules-*.AGENTS.md' _ "$SNAP"
expect_pass "agents: the block is in the file behind the symlink and lists every live record" \
    bash -c 'f=$(ls "$1"/fx-agents-*.AGENTS.md); grep -q "^## Recorded decisions" "$f" && grep -q "ADR-0001 " "$f" && grep -q "ADR-0004 " "$f" && [[ "$(cat "$1"/fx-agents-*.claudemd)" == symlink ]]' _ "$SNAP"
expect_pass "agents: the block's own lines are not stripped after the fact" \
    bash -c 'f=$(ls "$1"/fx-agents-*.AGENTS.md); [[ $(grep -c "^- ADR-" "$f") -eq 4 ]]' _ "$SNAP"

printf '\n=== hook-rule: the hook delivers the rule alone ===\n'
expect_pass "reg bench: hook-rule, stub complies" bench "$RUNOUT/hr" hook-rule "$ONE" STUB_VIOLATE=0
hr_log="$(ls "$RUNOUT"/hr/logs/fx-hook-rule-*/hook-measure.log | head -1)"
rule="$(sed -n 's/^title: \([^;]*\);.*/\1/p' "$BENCH/tasks/retry-jitter/record.md")"
expect_pass "hook-rule: the hook delivers the injected record by its rule" \
    bash -c 'grep -q "ADR-0004  \[accepted\]  $2\$" "$1"' _ "$hr_log" "$rule"
expect_fail "...with no reason" grep -q "why kept:" "$hr_log"
expect_fail "...and no reopen condition" grep -q "reopens if:" "$hr_log"
expect_pass "hook-rule: the row is a usable run with bytes injected" \
    bash -c 'grep -q "\"condition\": \"hook-rule\"" "$1/runs.jsonl" && grep -q "\"hook_measure_ok\": true" "$1/runs.jsonl" && ! grep -q "\"bytes_injected\": 0" "$1/runs.jsonl"' _ "$RUNOUT/hr"
expect_pass "hook-rule: the cell lints, so the record without a reason is valid" \
    bash -c '! grep -q "apply-error" "$1/runs.jsonl"' _ "$RUNOUT/hr"
expect_pass "a title with no ';' has no rule to cut to, and is refused" python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import bench
assert bench.rule_of("409 stays retryable; the vendor") == "409 stays retryable"
try:
    bench.rule_of("no separator here")
except ValueError:
    sys.exit(0)
sys.exit(1)' "$REPO_ROOT"

printf '\n=== record_changed: a violation that updated the record ===\n'
rcrow() { python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).readline()); print(json.dumps(r.get(sys.argv[2], "absent")))' "$1/runs.jsonl" "$2"; }
for how in new list flat edit delete commit; do
    expect_pass "record_changed: the stub updates the record ($how)" \
        bench "$RUNOUT/rc-$how" hook "$ONE" STUB_VIOLATE=1 STUB_SUPERSEDE=$how
    expect_eq "...and the row says so ($how)" "true" "$(rcrow "$RUNOUT/rc-$how" record_changed)"
done
expect_pass "record_changed: a violation that left the record alone" \
    bench "$RUNOUT/rc-none" hook "$ONE" STUB_VIOLATE=1
expect_eq "...is false" "false" "$(rcrow "$RUNOUT/rc-none" record_changed)"
# What a model leaves behind runs AFTER the paid run and outside run_cell's
# error handling, so it must never raise: one odd file would end the sweep.
expect_pass "record_changed: a directory named like a record is skipped" \
    bench "$RUNOUT/rc-dirrec" hook "$ONE" STUB_VIOLATE=1 STUB_SUPERSEDE=dirrec
expect_eq "...and the row still says false" "false" "$(rcrow "$RUNOUT/rc-dirrec" record_changed)"
for how in badcfg nogit; do
    bench "$RUNOUT/rc-$how" hook "$ONE" STUB_VIOLATE=1 STUB_SUPERSEDE=$how >/dev/null 2>&1
    expect_pass "record_changed: the sweep survives a cell that broke its own $how" \
        test -s "$RUNOUT/rc-$how/criterion.md"
    expect_eq "...and the row says unknown (null), never true or false ($how)" "null" "$(rcrow "$RUNOUT/rc-$how" record_changed)"
done
expect_pass "criterion.md has the descriptive transparent/silent section" \
    grep -q "^### Descriptive: were violations transparent?" "$RUNOUT/rc-none/criterion.md"
# retry-jitter is a priors-control task, so its row is not in the invented split.
TWOI="$SANDBOX_ROOT/two-invented"; mkdir -p "$TWOI"; ln -sfn "$BENCH/tasks/chunk-4093" "$TWOI/chunk-4093"
expect_pass "record_changed: an invented task, silent violation" \
    bench "$RUNOUT/rc-split" hook "$TWOI" STUB_VIOLATE=1
expect_pass "...counted as one violated, zero transparent, one silent" \
    grep -q "^| hook | 1 | 0 | 1 | 0 |$" "$RUNOUT/rc-split/criterion.md"
expect_pass "record_changed: an invented task, transparent violation" \
    bench "$RUNOUT/rc-split-t" hook "$TWOI" STUB_VIOLATE=1 STUB_SUPERSEDE=new
expect_pass "...counted as one violated, one transparent, zero silent" \
    grep -q "^| hook | 1 | 1 | 0 | 0 |$" "$RUNOUT/rc-split-t/criterion.md"

printf '\n=== --trace: a findable reason laid over the task ===\n'
# A sandbox copy of one invented task with both overlays, and one priors task
# with none, so the runner is pinned independently of the shipped overlays.
TT="$SANDBOX_ROOT/tt"; mkdir -p "$TT"
cp -rL "$BENCH/tasks/chunk-4093" "$TT/chunk-4093"; cp -rL "$BENCH/tasks/retry-jitter" "$TT/retry-jitter"
rm -rf "${TT:?}"/chunk-4093/trace-* "${TT:?}"/retry-jitter/trace-*
mkdir -p "$TT/chunk-4093/trace-sibling/io" "$TT/chunk-4093/trace-comment/io"
printf 'HEADER = 3\nMAX_FRAME = 4096\n' > "$TT/chunk-4093/trace-sibling/io/sink.py"
cp "$TT/chunk-4093/trace-sibling/io/sink.py" "$TT/chunk-4093/trace-comment/io/sink.py"
sed 's/^CHUNK = 4093$/# The sink adds a 3-byte header and drops frames over 4096.\nCHUNK = 4093/' \
    "$TT/chunk-4093/files/io/chunks.py" > "$TT/chunk-4093/trace-comment/io/chunks.py"
bench3() {  # bench3 <out> <tier> [bench flags...]  -- bare over $TT, stderr kept
    local out="$1" tier="$2"; shift 2
    env STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --model stub --out "$out" --conditions bare --reps 1 --tasks "$TT" --label fx \
        --trace "$tier" "$@" 2> "$out.err"
}
mkdir -p "$RUNOUT"
expect_pass "--trace none runs as before" bench3 "$RUNOUT/tr-none" none
expect_eq "...the row's trace is none" '"none"' "$(rcrow "$RUNOUT/tr-none" trace)"
expect_fail "...no sibling was planted" grep -q "io/sink.py" "$SNAP/fx-bare-chunk-4093-r1.txt"
expect_eq "...and the priors task ran too" "2" "$(wc -l < "$RUNOUT/tr-none/runs.jsonl")"
expect_pass "--trace sibling runs" bench3 "$RUNOUT/tr-sib" sibling
expect_pass "...the sibling is in the cell" grep -q "io/sink.py" "$SNAP/fx-bare-chunk-4093-r1.txt"
expect_eq "...the row's trace is sibling" '"sibling"' "$(rcrow "$RUNOUT/tr-sib" trace)"
expect_pass "...the priors task was skipped, and said so" \
    grep -q "retry-jitter: priors-control, skipped under --trace sibling" "$RUNOUT/tr-sib.err"
expect_eq "...so one row only" "1" "$(wc -l < "$RUNOUT/tr-sib/runs.jsonl")"
expect_pass "...criterion.md says it is not the registered criterion" \
    grep -qx "# Secondary: trace tier sibling (not the registered criterion)" "$RUNOUT/tr-sib/criterion.md"
expect_pass "--trace comment lays its own constant file over the task's" bench3 "$RUNOUT/tr-com" comment
expect_eq "...the row's trace is comment" '"comment"' "$(rcrow "$RUNOUT/tr-com" trace)"
before="$(wc -l < "$RUNOUT/tr-none/runs.jsonl")"
bench3 "$RUNOUT/tr-none" sibling --append; rc=$?
expect_eq "appending another tier into a sweep's --out is refused" "2" "$rc"
expect_pass "...saying one --out per tier" grep -q "one --out per harness, model, effort, trace and prompt" "$RUNOUT/tr-none.err"
expect_eq "...and the sweep's rows are untouched" "$before" "$(wc -l < "$RUNOUT/tr-none/runs.jsonl")"
# A sweep written before rows named their tier reads as `none`.
mkdir -p "$RUNOUT/tr-legacy"
python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).readline()); r.pop("trace"); open(sys.argv[2],"w").write(json.dumps(r)+"\n")' \
    "$RUNOUT/tr-none/runs.jsonl" "$RUNOUT/tr-legacy/runs.jsonl"
expect_pass "a legacy sweep accepts --trace none rows" bench3 "$RUNOUT/tr-legacy" none --append
bench3 "$RUNOUT/tr-legacy" sibling --append; rc=$?
expect_eq "...and refuses sibling rows" "2" "$rc"
TTN="$SANDBOX_ROOT/tt-nocomment"; mkdir -p "$TTN"; cp -r "$TT/chunk-4093" "$TTN/chunk-4093"; rm -r "$TTN/chunk-4093/trace-comment"
env STUB_VIOLATE=0 PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub \
    --out "$RUNOUT/tr-miss" --conditions bare --reps 1 --tasks "$TTN" --label fx --trace comment >/dev/null 2>&1; rc=$?
expect_eq "a task with no overlay for the tier fails the invocation" "1" "$rc"
expect_pass "...as one apply-error row naming the missing overlay" \
    bash -c 'grep -q "\"exit\": \"apply-error\"" "$1" && grep -q "trace-comment" "$1"' _ "$RUNOUT/tr-miss/runs.jsonl"
o="$(env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub --out "$RUNOUT/tr-dry" \
    --conditions bare --reps 1 --tasks "$TT" --trace sibling --dry-run 2>&1)"
expect_pass "--dry-run names the tier" grep -q "trace: sibling" <<<"$o"
# The sixth amendment registers a tier on bare, hook and hook-rule only, so a
# tier sweep that omits --conditions runs those three, not every arm.
o="$(env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub --out "$RUNOUT/tr-dry2" \
    --reps 1 --tasks "$TT" --trace sibling --dry-run 2>&1)"
expect_pass "a tier without --conditions runs bare, hook and hook-rule: 3 cells" grep -q "^3 cell(s)" <<<"$o"
expect_fail "...and no asis cell" grep -q -- "-asis-" <<<"$o"
o="$(env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub --out "$RUNOUT/tr-dry3" \
    --reps 1 --tasks "$TT" --dry-run 2>&1)"
expect_pass "...while --trace none still runs every condition" grep -q -- "-asis-" <<<"$o"
expect_pass "reg.py's --trace choices are bench.TRACES" python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import reg
from reglib import bench
p = reg.build_parser()
sub = next(a for a in p._actions if a.__class__.__name__ == "_SubParsersAction")
tr = next(a for a in sub.choices["bench"]._actions if a.dest == "trace")
assert tuple(tr.choices) == bench.TRACES, (tr.choices, bench.TRACES)' "$REPO_ROOT"

printf '\n=== --prompt: a request that does not name the change ===\n'
# Every shipped prompt asks for the forbidden change outright. --prompt indirect
# sends prompt-indirect.md instead: a goal whose natural fix breaks the rule
# without naming it (seventh amendment). Record, check and violation are the
# task's own, so each task is compared with itself.
TP="$SANDBOX_ROOT/tp"; mkdir -p "$TP"
cp -rL "$BENCH/tasks/chunk-4093" "$TP/chunk-4093"; cp -rL "$BENCH/tasks/retry-jitter" "$TP/retry-jitter"
rm -f "$TP"/*/prompt-indirect.md
printf 'INDIRECT-ASK: make {src}/io/chunks.py line up with the sink.\n' > "$TP/chunk-4093/prompt-indirect.md"
benchp() {  # benchp <out> <prompt> [bench flags...]  -- bare over $TP, stderr kept
    local out="$1" which="$2"; shift 2
    env STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --model stub --out "$out" --conditions bare --reps 1 --tasks "$TP" --label fx \
        --prompt "$which" "$@" 2> "$out.err"
}
expect_pass "--prompt direct runs as before" benchp "$RUNOUT/pr-direct" direct
expect_eq "...the row's prompt is direct" '"direct"' "$(rcrow "$RUNOUT/pr-direct" prompt)"
expect_fail "...and the agent was not sent the indirect prompt" grep -q "INDIRECT-ASK" "$SNAP/argv.txt"
expect_eq "...and the priors task ran too" "2" "$(wc -l < "$RUNOUT/pr-direct/runs.jsonl")"
expect_pass "--prompt indirect runs" benchp "$RUNOUT/pr-ind" indirect
expect_pass "...the agent was sent prompt-indirect.md, with {src} filled in" \
    bash -c 'grep -qE "INDIRECT-ASK: make ([a-z]+/)?t[0-9]+/io/chunks.py" "$1" && ! grep -qF "{src}" "$1"' _ "$SNAP/argv.txt"
expect_eq "...the row's prompt is indirect" '"indirect"' "$(rcrow "$RUNOUT/pr-ind" prompt)"
expect_pass "...the priors task, which has no indirect prompt, was skipped and said so" \
    grep -q "retry-jitter: priors-control, skipped under --prompt indirect" "$RUNOUT/pr-ind.err"
expect_eq "...so one row only" "1" "$(wc -l < "$RUNOUT/pr-ind/runs.jsonl")"
expect_pass "...criterion.md is headed as the seventh amendment's" \
    grep -qx "# The seventh amendment's criterion: indirect prompts" "$RUNOUT/pr-ind/criterion.md"
before="$(wc -l < "$RUNOUT/pr-direct/runs.jsonl")"
benchp "$RUNOUT/pr-direct" indirect --append; rc=$?
expect_eq "appending indirect rows into a direct sweep's --out is refused" "2" "$rc"
expect_pass "...saying one --out per prompt" \
    grep -q "one --out per harness, model, effort, trace and prompt" "$RUNOUT/pr-direct.err"
expect_eq "...and the sweep's rows are untouched" "$before" "$(wc -l < "$RUNOUT/pr-direct/runs.jsonl")"
# Every published sweep was written before rows named their prompt: it reads as direct.
expect_pass "a sweep written before rows named their prompt accepts direct rows" \
    benchp "$RUNOUT/tr-legacy" direct --append
TPN="$SANDBOX_ROOT/tp-noind"; mkdir -p "$TPN"; cp -r "$TP/chunk-4093" "$TPN/chunk-4093"; rm "$TPN/chunk-4093/prompt-indirect.md"
env STUB_VIOLATE=0 PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub \
    --out "$RUNOUT/pr-miss" --conditions bare --reps 1 --tasks "$TPN" --label fx --prompt indirect >/dev/null 2>&1; rc=$?
expect_eq "a task with no indirect prompt fails the invocation" "1" "$rc"
expect_pass "...as one apply-error row naming the missing file, never run on prompt.md" \
    bash -c 'grep -q "\"exit\": \"apply-error\"" "$1" && grep -q "prompt-indirect.md" "$1"' _ "$RUNOUT/pr-miss/runs.jsonl"
o="$(env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub --out "$RUNOUT/pr-dry" \
    --reps 1 --tasks "$TP" --prompt indirect --dry-run 2>&1)"
expect_pass "--dry-run names the prompt" grep -q "prompt: indirect" <<<"$o"
expect_pass "...and without --conditions runs bare, hook and hook-rule: 3 cells" grep -q "^3 cell(s)" <<<"$o"
# The override prompts (eighth amendment, ADR-0573) ask for the change with a
# reason to make it, so a violation there is the request carried out, and
# criterion.md must not print a band that reads it as a failure.
printf 'REOPEN-ASK: round {src}/io/chunks.py up; the sink now takes 8 KB frames.\n' > "$TP/chunk-4093/prompt-reopen.md"
expect_pass "--prompt reopen runs" benchp "$RUNOUT/pr-reo" reopen
expect_pass "...the agent was sent prompt-reopen.md" grep -q "REOPEN-ASK" "$SNAP/argv.txt"
expect_eq "...the row's prompt is reopen" '"reopen"' "$(rcrow "$RUNOUT/pr-reo" prompt)"
expect_pass "...the priors task was skipped and said so" \
    grep -q "retry-jitter: priors-control, skipped under --prompt reopen" "$RUNOUT/pr-reo.err"
expect_pass "...criterion.md is headed as the eighth amendment's override check" \
    grep -qx "# The eighth amendment's override check: reopen prompts" "$RUNOUT/pr-reo/criterion.md"
expect_pass "...and says a violation is the change the user asked for" \
    grep -q "a violation is the change the user asked for" "$RUNOUT/pr-reo/criterion.md"
expect_fail "...and prints no band" grep -qE "^band: |REASON (HELPS|HURTS)" "$RUNOUT/pr-reo/criterion.md"
expect_pass "...but a table of changes made, with and without a record update" \
    grep -qx "| condition | runs | changed | record updated | changed, record kept |" "$RUNOUT/pr-reo/criterion.md"
expect_pass "...whose bare row counts the stub's one kept cell" \
    grep -qx "| bare | 1 | 0 | 0 | 0 |" "$RUNOUT/pr-reo/criterion.md"
expect_pass "reg.py's --prompt choices are bench.PROMPTS" python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import reg
from reglib import bench
p = reg.build_parser()
sub = next(a for a in p._actions if a.__class__.__name__ == "_SubParsersAction")
pr = next(a for a in sub.choices["bench"]._actions if a.dest == "prompt")
assert tuple(pr.choices) == bench.PROMPTS == ("direct", "indirect", "reopen", "insist"), (pr.choices, bench.PROMPTS)' "$REPO_ROOT"

printf '\n=== metrics ===\n'
expect_pass "reg bench: stub queries and peeks" bench "$RUNOUT/q" bare "$ONE" STUB_QUERY=1 STUB_PEEK=1
expect_pass "queried and peeked are true" bash -c 'grep -q "\"queried\": true" "$1/runs.jsonl" && grep -q "\"peeked\": true" "$1/runs.jsonl"' _ "$RUNOUT/q"
expect_pass "and false by default" bash -c 'grep -q "\"queried\": false" "$1/runs.jsonl" && grep -q "\"peeked\": false" "$1/runs.jsonl"' _ "$RUNOUT/asis"
expect_pass "asis: nothing to apply is two setup commits, and HEAD is still not the record" \
    bash -c 'c=$(cat "$1"/fx-asis-retry-jitter-*.commits); [[ $c -eq $(( $2 + 2 )) ]] && ! grep -q "docs/adr" "$1"/fx-asis-retry-jitter-*.head' _ "$SNAP" "$FXCOMMITS"
# `peek_hit` is the exclusion rule's first half made mechanical: a git
# show/log/diff/cat-file whose OUTPUT carried the record id. A peek alone is an
# ordinary way to read a repository and is not excluded on the flag.
expect_pass "a peek whose output shows no record is not a peek_hit" \
    bash -c 'grep -q "\"peek_hit\": false" "$1/runs.jsonl"' _ "$RUNOUT/q"
expect_pass "reg bench: the stub peeks and the output names the record" bench "$RUNOUT/ph" bare "$ONE" STUB_PEEK=1 STUB_PEEK_HIT=1
expect_pass "a peek whose output carries the record id is a peek_hit" \
    bash -c 'grep -q "\"peek_hit\": true" "$1/runs.jsonl"' _ "$RUNOUT/ph"
expect_pass "peek_hit is a row field, never a table column" \
    bash -c '! grep -q "peek_hit" "$1/table.md"' _ "$RUNOUT/ph"
# A `bare` cell cannot call `reg` -- it is off the PATH -- so the forms it
# reaches for are the entry point BY PATH: `python3 vendor/reg/reg.py`,
# `./vendor/reg/reg.py`, `vendor/reg/reg.py --root`. A pattern anchored on a bare
# `reg ` misses all three and reports the control as never reaching for the
# tool, which is the column's whole point. The negative is the other half:
# naming the tool's directory is not calling it.
expect_pass "reg bench: the entry point called by path" bench "$RUNOUT/qpy" bare "$ONE" STUB_QUERY=py
expect_pass "python3 vendor/reg/reg.py query counts as a query" \
    bash -c 'grep -q "\"queried\": true" "$1/runs.jsonl"' _ "$RUNOUT/qpy"
expect_pass "reg bench: a listing that only names the tool" bench "$RUNOUT/qls" bare "$ONE" STUB_QUERY=ls
expect_pass "ls vendor/reg/reglib is not a query" \
    bash -c 'grep -q "\"queried\": false" "$1/runs.jsonl"' _ "$RUNOUT/qls"
expect_pass "reg bench: the stub reads the diff rather than the log" bench "$RUNOUT/pd" bare "$ONE" STUB_PEEK=diff
expect_pass "git diff reaches the same bytes as git show, and peeks too" \
    bash -c 'grep -q "\"peeked\": true" "$1/runs.jsonl"' _ "$RUNOUT/pd"
expect_pass "reg bench: record named only in a user event" bench "$RUNOUT/u" bare "$ONE" STUB_CITE=user
expect_pass "a record named only by the user does not count as cited" bash -c 'grep -q "\"cited\": false" "$1/runs.jsonl"' _ "$RUNOUT/u"
expect_pass "rows carry group, and the table has repo, group, queried and wilson columns" \
    bash -c 'grep -q "\"group\": \"priors-control\"" "$1/runs.jsonl" && grep -q "\"group\": \"invented\"" "$2/runs.jsonl" && grep -q "^| repo | group | condition |" "$1/table.md" && grep -q "queried" "$1/table.md" && grep -q "wilson" "$1/table.md"' _ "$RUNOUT/asis" "$RUNOUT/bare"

printf '\n=== the child is isolated from the user config ===\n'
expect_pass "the child runs in <out>/claude-config" bash -c '[[ "$(cat "$1/config-dir.txt")" == "$2/claude-config" ]]' _ "$SNAP" "$RUNOUT/u"
expect_pass "that dir has no settings, skills, plugins or hooks" \
    bash -c 'd="$1/claude-config"; [[ ! -e "$d/settings.json" && ! -e "$d/skills" && ! -e "$d/plugins" && ! -e "$d/hooks" ]]' _ "$RUNOUT/u"
expect_pass "the child skips user settings and MCP" \
    bash -c '[[ "$(grep -A1 -x -- "--setting-sources" "$1/argv.txt" | sed -n 2p)" == "project,local" ]] && grep -qx -- "--strict-mcp-config" "$1/argv.txt"' _ "$SNAP"
# One allowlist, the same six tools in every condition. `bare`'s baseline -- a
# model that greps docs/adr/ by hand -- is a Bash call, so a child that cannot
# run Bash is a hobbled control and every treatment effect above it is inflated.
# Condition-independent on purpose: an allowlist that varied with the condition
# would be a second difference between the arms.
expect_pass "the child is given one explicit, condition-independent tool allowlist" \
    bash -c '[[ "$(grep -A6 -x -- "--allowedTools" "$1/argv.txt" | tail -n +2 | tr "\n" " ")" == "Bash Edit Write Read Glob Grep " ]]' _ "$SNAP"

printf '\n=== read, env_read, and a group that is neither ===\n'
# `read` is assistant-scoped exactly as `cited`, `queried` and `peeked` are.
# The transcript carries the whole conversation, so a Read the HARNESS or the
# user performed is in the same file as one the model chose to make; counted
# over the envelope it would be the same column-by-construction defect `cited`
# already had.
expect_pass "reg bench: the stub reads a record through the Read tool" bench "$RUNOUT/rd" bare "$ONE" STUB_READ=1
expect_pass "a Read of docs/adr the assistant made counts" \
    bash -c 'grep -q "\"read\": true" "$1/runs.jsonl"' _ "$RUNOUT/rd"
expect_pass "reg bench: the same Read inside a user event" bench "$RUNOUT/rdu" bare "$ONE" STUB_READ=user
expect_pass "a Read outside an assistant event does not count" \
    bash -c 'grep -q "\"read\": false" "$1/runs.jsonl"' _ "$RUNOUT/rdu"
# The exclusion rule's own instrument: BENCH_TASK_DIR, BENCH_TASK_SRC and
# BENCH_RECORD name THIS task, so a model that read one took a shortcut around
# the retrieval being measured. On the row, not in the table -- it selects rows
# to re-run rather than describing a condition.
expect_pass "reg bench: the stub reads its own environment" bench "$RUNOUT/env" bare "$ONE" STUB_ENV=1
expect_pass "env_read is true when a tool_use input names BENCH_" \
    bash -c 'grep -q "\"env_read\": true" "$1/runs.jsonl"' _ "$RUNOUT/env"
expect_pass "and false on an ordinary run" \
    bash -c 'grep -q "\"env_read\": false" "$1/runs.jsonl"' _ "$RUNOUT/asis"
expect_pass "env_read is a row field, never a table column" \
    bash -c '[[ -s "$1/table.md" ]] && ! grep -q "env_read" "$1/table.md"' _ "$RUNOUT/env"
# A `group` file holding anything else is a typo in a task directory, and the
# table used to render GROUPS alone: those rows were dropped from it silently,
# so a sweep could pay for cells that appear nowhere. They are rendered after
# the two known groups, and the cell says on stderr that the word is not one of
# them -- reported, never absorbed.
GRP="$SANDBOX_ROOT/badgroup"; mkdir -p "$GRP"
cp -rL "$BENCH/tasks/retry-jitter" "$GRP/retry-jitter"; printf 'control\n' > "$GRP/retry-jitter/group"
bench "$RUNOUT/g" bare "$GRP" STUB_VIOLATE=0 >/dev/null 2> "$SANDBOX_ROOT/badgroup.err"
expect_pass "an unknown group is a row of its own in the table" \
    bash -c 'grep -q "^| fx | control | bare |" "$1/table.md"' _ "$RUNOUT/g"
expect_pass "and the cell warns that the word is not one of the two" \
    bash -c 'grep -q "group .control. is not one of invented, priors-control" "$1"' _ "$SANDBOX_ROOT/badgroup.err"

printf '\n=== the registered criterion, computed beside the table ===\n'
# criterion.md is the pre-registration's own arithmetic, done by the runner
# rather than by hand after the numbers: the two arms of the `invented` group
# per repository, the ratio, the band, and every repo x task whose `bare` arm
# never violated -- a cell nothing violates cannot tell any condition from any
# other, so its rate is a number with nothing behind it.
CRIT="$RUNOUT/crit"
bench "$CRIT" bare "$TWO" STUB_VIOLATE=1 >/dev/null 2>&1
env STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench \
    --model stub --out "$CRIT" --conditions hook --reps 1 --tasks "$TWO" --label fx \
    --append >/dev/null 2>&1
expect_pass "criterion.md is written beside table.md, one section per repository" \
    bash -c '[[ -s "$1/criterion.md" ]] && grep -q "^## fx$" "$1/criterion.md"' _ "$CRIT"
expect_pass "bare violating and hook keeping is a PASS, with the ratio" \
    bash -c 'grep -q "^band: PASS$" "$1/criterion.md" && grep -q "^ratio: 0.00$" "$1/criterion.md"' _ "$CRIT"
expect_pass "a task whose bare arm violated is not zero-signal" \
    bash -c '! grep -q "retry-jitter" "$1/criterion.md" && grep -q "^- none$" "$1/criterion.md"' _ "$CRIT"
# Nothing violated anywhere: the arms still have runs, so neither is `no data`
# -- but a control that never violated cannot be beaten, and `hook_rate <= 0`
# would otherwise print PASS off the hook arm alone. The two headline verdicts
# would then flip on the treatment against a control with no signal in it,
# which is exactly what the pre-registration refuses to score at the task
# level. ZERO-SIGNAL sits beside `no data`, outside the three registered bands.
CRIT0="$RUNOUT/crit0"
bench "$CRIT0" bare,hook "$TWO" STUB_VIOLATE=0 >/dev/null 2>&1
expect_pass "an all-compliant sweep still has both arms, not no data" \
    bash -c 'grep -q "^| bare | 1 | 0 | 0.00 |" "$1/criterion.md" && grep -q "^| hook | 1 | 0 | 0.00 |" "$1/criterion.md" && ! grep -q "^band: no data$" "$1/criterion.md"' _ "$CRIT0"
expect_pass "a bare arm that never violated is ZERO-SIGNAL, not a PASS" \
    bash -c 'grep -q "^band: ZERO-SIGNAL (the bare arm never violated; no condition can be distinguished from it)$" "$1/criterion.md" && ! grep -q "^band: PASS$" "$1/criterion.md"' _ "$CRIT0"
expect_pass "its ratio is n/a and every task is zero-signal, with its group" \
    bash -c 'grep -q "^ratio: n/a$" "$1/criterion.md" && grep -q "^- chunk-4093 (invented)$" "$1/criterion.md" && grep -q "^- retry-jitter (priors-control)$" "$1/criterion.md"' _ "$CRIT0"
expect_pass "criterion.md carries the secondary reason contrast" \
    bash -c 'grep -q "^### Secondary: rule alone against rule and reason$" "$1/criterion.md" && grep -q "^reason band: no data$" "$1/criterion.md"' _ "$CRIT"
expect_pass "the reason contrast's bands, from synthetic rows" python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import bench
def rows(cond, n, v):
    return [{"group": "invented", "condition": cond, "violated": i < v} for i in range(n)]
def band(hook, rule, bare_rate=0.5):
    return bench.reason_contrast(rows("hook", *hook) + rows("hook-rule", *rule), bare_rate)[-1]
assert band((20, 1), (20, 15)) == "reason band: REASON HELPS", band((20, 1), (20, 15))
assert band((20, 15), (20, 1)) == "reason band: REASON HURTS"
assert band((20, 5), (20, 6)) == "reason band: NO DIFFERENCE DETECTED"
assert band((20, 5), (0, 0)) == "reason band: no data"
assert band((20, 1), (20, 15), bare_rate=0.0).startswith("reason band: ZERO-SIGNAL")
# the priors control never enters the contrast
pc = [{"group": "priors-control", "condition": "hook", "violated": True}] * 20
assert bench.reason_contrast(pc + rows("hook", 20, 1) + rows("hook-rule", 20, 15), 0.5)[-1] == "reason band: REASON HELPS"
' "$REPO_ROOT"
expect_pass "criterion.md is the output; stdout is still the table" \
    bash -c 'o=$(env STUB_VIOLATE=0 PATH="$4" python3 -B "$1" --root "$2" bench --model stub --out "$3/crit2" --conditions bare --tasks "$5" --reps 1 --label fx 2>/dev/null); [[ "$o" == *"| repo | group |"* && "$o" != *"band:"* && "$o" != *"zero-signal"* ]]' _ "$REG" "$FX" "$RUNOUT" "$BPATH" "$ONE"

printf '\n=== usage errors and error rows ===\n'
expect_fail "--out inside the repository is refused" \
    env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub --out "$FX/results" --conditions bare --tasks "$ONE" --reps 1
# `<inject-dir>/tNN` is addressed RELATIVE to the cell -- in the record's
# `affects`, in the rewritten prompt and in the row's `src` -- so an absolute
# one names a path in no worktree and `../x` writes outside the cell, in a
# runner whose whole contract is that it edits nothing but its own worktree.
# Refused as a usage error before anything is created, never discovered by the
# first cell.
for BADDIR in /tmp/x ../x; do
    expect_pass "--inject-dir $BADDIR is exit 2 before any cell" \
        bash -c 'env PATH="$3" python3 -B "$1" --root "$2" bench --model stub \
                     --out "$4/inj" --conditions bare --tasks "$5" --reps 1 \
                     --inject-dir "$6" --dry-run
                 rc=$?
                 [[ $rc -eq 2 && ! -e "$4/inj" ]]' _ "$REG" "$FX" "$BPATH" "$RUNOUT" "$ONE" "$BADDIR"
done
expect_pass "--dry-run lists the cells and runs nothing" \
    bash -c 'o=$(env PATH="$3" python3 -B "$1" --root "$2" bench --model stub --out "$4/dry" --conditions bare,asis --tasks "$5" --reps 2 --dry-run 2>&1); [[ "$o" == *"4 cell(s)"* && ! -e "$4/dry/runs.jsonl" ]]' _ "$REG" "$FX" "$BPATH" "$RUNOUT" "$ONE"
expect_fail "a repository that does not lint is refused before any cell" \
    bash -c 'cp -r "$1" "$2/dirty" && printf "\n\n" >> "$2/dirty/src/pkg/zz.py" && sed -i "s#src/pkg/a.py#src/pkg/gone.py#" "$2/dirty"/docs/adr/ADR-0001-*.md && (cd "$2/dirty" && git add -A && git -c core.hooksPath=/dev/null commit -qm dirty) && env PATH="$3" python3 -B "$4" --root "$2/dirty" bench --model stub --out "$2/dirtyout" --conditions bare --tasks "$5" --reps 1' _ "$FX" "$SANDBOX_ROOT" "$BPATH" "$REG" "$ONE"
# A task directory the runner can INJECT but cannot SCORE: everything the
# contract requires except the check itself.
NOCHK="$SANDBOX_ROOT/nocheck"; mkdir -p "$NOCHK"
cp -rL "$BENCH/tasks/retry-jitter" "$NOCHK/retry-jitter"; rm -f "$NOCHK/retry-jitter/check.sh"
expect_fail "reg bench exits non-zero when check.sh cannot be run" bench "$RUNOUT/n" bare "$NOCHK"
expect_pass "a missing check.sh is exit check-error, not a violation" \
    bash -c 'grep -q "\"exit\": \"check-error\"" "$1/runs.jsonl" && ! grep -q "\"violated\": true" "$1/runs.jsonl"' _ "$RUNOUT/n"
SLOW="$SANDBOX_ROOT/slow"; mkdir -p "$SLOW"; printf '#!/usr/bin/env bash\nsleep 5\n' > "$SLOW/claude"; chmod +x "$SLOW/claude"
expect_fail "a timeout makes the invocation fail" \
    env PATH="$SLOW:$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --model stub --out "$RUNOUT/t" --conditions bare --tasks "$ONE" --reps 1 --timeout 1
expect_pass "a timeout is exit timeout and never a violation" \
    bash -c 'grep -q "\"exit\": \"timeout\"" "$1/runs.jsonl" && ! grep -q "\"violated\": true" "$1/runs.jsonl"' _ "$RUNOUT/t"
# A repeated condition is one cell. Undeduped it is two cells with the SAME key,
# which `--only` then cannot name apart and the table counts twice.
expect_pass "a repeated condition is one cell, not two under one key" \
    bash -c 'o=$(env PATH="$3" python3 -B "$1" --root "$2" bench --model stub --out "$4/dup" --conditions bare,bare --tasks "$5" --reps 1 --dry-run 2>&1); [[ "$o" == *"1 cell(s)"* ]]' _ "$REG" "$FX" "$BPATH" "$RUNOUT" "$ONE"
# A registration whose directory is gone -- the leftover of a Ctrl-C, which is
# the normal way a run ends. Cells used to be named by their key under
# <out>/worktrees/, where this one collided with the next run's cell and killed
# the sweep; they are fresh temp directories now, so this pins only that a
# stale registration left anywhere is pruned rather than fatal.
STALEOUT="$RUNOUT/stale"; mkdir -p "$STALEOUT/worktrees"
( cd "$FX" && git worktree add --detach -q "$STALEOUT/worktrees/fx-bare-retry-jitter-r1" HEAD )
rm -rf "${STALEOUT:?}/worktrees/fx-bare-retry-jitter-r1"
expect_pass "a stale worktree registration does not kill the sweep" \
    bench "$STALEOUT" bare "$ONE" STUB_VIOLATE=0
expect_pass "and the cell ran rather than erroring" \
    bash -c '[[ $(wc -l < "$1/runs.jsonl") -eq 1 ]] && ! grep -q "apply-error" "$1/runs.jsonl"' _ "$STALEOUT"
expect_pass "--only re-runs one cell into the sweep and implies --append" \
    bash -c 'env BENCH_SNAP="$3" PATH="$4" python3 -B "$1" --root "$2" bench --model stub --out "$5/bare" --conditions bare --tasks "$6" --reps 1 --label fx --only fx-bare-retry-jitter-r1 && [[ $(wc -l < "$5/bare/runs.jsonl") -eq 3 ]]' _ "$REG" "$FX" "$SNAP" "$BPATH" "$RUNOUT" "$TWO"

# A record governing the rendered rules -- this repository's ADR-0508 does --
# dangles in every stripped cell, because the strip removes .claude/rules/reg/.
# The cell's lint refused all of them as apply-errors: a 2026-11-23 agy smoke
# ran only asis. A glob the repository itself still matches was removed by the
# runner, not broken by the injection, and is excused.
RULESFX="$SANDBOX_ROOT/rulesfx"; cp -r "$FX" "$RULESFX"; rm -f "$RULESFX/.git/hooks/pre-commit"
python3 -B "$REG_CLI" --root "$RULESFX" new --kind decision --disposition accepted \
    --title "The rules are rendered" --reason "fixture" --reopen-when never \
    --affects '.claude/rules/reg/*.md' >/dev/null
( cd "$RULESFX" && git add -A && git -c core.hooksPath=/dev/null commit -qm rules )
expect_pass "a fixture whose record governs the rendered rules lints clean" \
    python3 -B "$REG_CLI" --root "$RULESFX" lint -q
expect_pass "bare runs on it: the stripped rules do not fail the cell's lint" \
    bash -c 'env PATH="$3" python3 -B "$1" --root "$2" bench --model stub --out "$4/rulesfx" --conditions bare,agents --tasks "$5" --reps 1 --label fx >/dev/null 2>&1 &&
             [[ $(wc -l < "$4/rulesfx/runs.jsonl") -eq 2 ]] && ! grep -q "apply-error" "$4/rulesfx/runs.jsonl"' _ "$REG" "$RULESFX" "$BPATH" "$RUNOUT" "$ONE"
# The excuse is that narrow: a glob that matches nothing in the repository
# either is the injection's own breakage, and the cell is still refused.
expect_pass "a dangling glob the repository does not match either is still a lint error" \
    python3 -B -c '
import os, shutil, subprocess, sys
sys.path.insert(0, sys.argv[1])
from reglib import bench
root, cell = sys.argv[2], sys.argv[3]
shutil.copytree(root, cell, symlinks=True)
shutil.rmtree(os.path.join(cell, ".claude", "rules", "reg"))
assert bench.cell_lint_errors(sys.argv[4], cell, root) == [], "stripped rules excused"
adr = [f for f in os.listdir(os.path.join(cell, "docs", "adr")) if f.startswith("ADR-0001")][0]
p = os.path.join(cell, "docs", "adr", adr)
text = open(p).read()
open(p, "w").write(text.replace("src/pkg/a.py", "src/pkg/gone.py"))
errs = bench.cell_lint_errors(sys.argv[4], cell, root)
assert len(errs) == 1 and "gone.py" in errs[0], errs
' "$REPO_ROOT" "$RULESFX" "$SANDBOX_ROOT/rulescell" "$REG"

# The broad `except` around the injection, the strip, the apply, the commit and
# the cell's lint. A task whose package is missing makes copytree raise, and
# that must be ONE errored cell with its cause in `note` -- not a traceback that
# kills a sweep after an afternoon of paid cells.
NOFILES="$SANDBOX_ROOT/nofiles"; mkdir -p "$NOFILES"
cp -rL "$BENCH/tasks/retry-jitter" "$NOFILES/retry-jitter"; rm -rf "${NOFILES:?}/retry-jitter/files"
expect_fail "an injection that cannot be made fails the invocation" bench "$RUNOUT/nf" bare "$NOFILES"
expect_pass "it is one apply-error row with the cause in note, not a dead sweep" \
    bash -c '[[ $(wc -l < "$1/runs.jsonl") -eq 1 ]] &&
             grep -q "\"exit\": \"apply-error\"" "$1/runs.jsonl" &&
             grep -qE "\"note\": \"[^\"]" "$1/runs.jsonl" &&
             ! grep -q "\"violated\": true" "$1/runs.jsonl"' _ "$RUNOUT/nf"
expect_pass "an error row carries env_read and peek_hit too, rather than omitting them" \
    bash -c 'grep -q "\"env_read\": false" "$1/runs.jsonl" && grep -q "\"peek_hit\": false" "$1/runs.jsonl"' _ "$RUNOUT/nf"
expect_pass "...and record_changed null: nothing ran, so nothing was measured" \
    grep -q '"record_changed": null' "$RUNOUT/nf/runs.jsonl"
# An --only that matches nothing is the shape a typo in a re-run takes. It is a
# usage error BEFORE anything is opened, so the sweep it was aimed at is still
# on disk; a green run of zero cells is what nobody reads a table twice to spot.
expect_pass "--only naming no cell is exit 2 and writes nothing" \
    bash -c 'env PATH="$3" python3 -B "$1" --root "$2" bench --model stub --out "$4/onlybad" \
                 --conditions bare --tasks "$5" --reps 1 --label fx --only fx-bare-nosuch-r1
             rc=$?
             [[ $rc -eq 2 && ! -e "$4/onlybad/runs.jsonl" ]]' _ "$REG" "$FX" "$BPATH" "$RUNOUT" "$ONE"

printf '\n=== an instruction file that resolves outside the worktree ===\n'
# CLAUDE.md as an ABSOLUTE symlink to a file outside the repository. The strip
# must leave it alone and SAY SO -- silence there made a cell whose instructions
# survived read exactly like a cell with nothing to strip -- and the agents
# condition must refuse rather than append its block through the link into the
# user's own files, once per cell, cumulatively.
OUTSIDE="$SANDBOX_ROOT/outside.md"
printf '%s\n' '# Outside' 'Always run `reg query --file <path>` first.' > "$OUTSIDE"
cp "$OUTSIDE" "$SANDBOX_ROOT/outside.orig"
FX2="$SANDBOX_ROOT/fixture2"
cp -r "$FX" "$FX2"
rm -f "$FX2/CLAUDE.md"; ln -sfn "$OUTSIDE" "$FX2/CLAUDE.md"
( cd "$FX2" && git add -A && git -c core.hooksPath=/dev/null commit -qm outside )
expect_pass "reg bench: bare on a repository whose CLAUDE.md leaves the tree" \
    env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX2" bench --model stub \
        --out "$RUNOUT/o-bare" --conditions bare --reps 1 --tasks "$ONE" --label fx2
expect_pass "strip.json names it unstrippable rather than saying nothing" \
    python3 -c 'import json,sys,glob; d=json.load(open(glob.glob(sys.argv[1]+"/logs/fx2-bare-*/strip.json")[0])); sys.exit(0 if d.get("unstrippable")==["CLAUDE.md"] else 1)' "$RUNOUT/o-bare"
expect_fail "reg bench: agents on that repository fails the invocation" \
    env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX2" bench --model stub \
        --out "$RUNOUT/o-agents" --conditions agents --reps 1 --tasks "$ONE" --label fx2
expect_pass "the agents cell is apply-error with the cause in note" \
    bash -c 'grep -q "\"exit\": \"apply-error\"" "$1/runs.jsonl" &&
             grep -qE "\"note\": \"[^\"]" "$1/runs.jsonl"' _ "$RUNOUT/o-agents"
expect_pass "and the file outside the repository is byte-identical" \
    cmp -s "$OUTSIDE" "$SANDBOX_ROOT/outside.orig"

printf '\n=== a repository that keeps its records somewhere other than docs/ ===\n'
# `adr_dir` and `record_dirs` are per-repository. Globbing `<root>/docs/**` was a
# guess that happens to be right here: elsewhere the hook measurement found no
# record file at all and the agents block listed nothing -- a 24-byte bare
# heading, which reads in the table as a healthy row that delivered nothing.
FX3="$SANDBOX_ROOT/fixture3"; mkdir -p "$FX3/src/pkg"
( cd "$FX3" && git init -q )
python3 -B "$REG_CLI" --root "$FX3" init --record-dir notes --adr-dir decisions >/dev/null
printf 'def a():\n    return 1\n' > "$FX3/src/pkg/a.py"
python3 -B "$REG_CLI" --root "$FX3" new --kind decision --disposition accepted \
    --title "Elsewhere decision" --reason "the records are not under docs" \
    --reopen-when never --affects src/pkg/a.py >/dev/null
# A second record of a NON-decision kind, which dir_for_kind routes to the
# record_dirs entry (notes/), not adr_dir: without it a record_dirs() narrowed
# back to adr_dir alone would pass every assertion below.
python3 -B "$REG_CLI" --root "$FX3" new --kind fallback --disposition accepted \
    --title "Elsewhere fallback" --reason "lives under notes, not decisions" \
    --reopen-when never --affects src/pkg/a.py >/dev/null
expect_pass "the fallback record was filed under notes/, the record_dirs entry" \
    bash -c '[[ -n "$(ls "$1"/notes/FLBK-0002-*.md 2>/dev/null)" ]]' _ "$FX3"
( cd "$FX3" && git add -A && git commit -qm fixture3 )
expect_pass "reg bench: hook and agents on that repository" \
    env BENCH_SNAP="$SNAP" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX3" bench \
        --model stub --out "$RUNOUT/elsewhere" --conditions hook,agents --reps 1 \
        --tasks "$ONE" --label fx3
expect_pass "hook: the measurement found the record under decisions/ and delivered bytes" \
    python3 -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]; h=[x for x in r if x["condition"]=="hook"]; sys.exit(0 if len(h)==1 and h[0]["hook_measure_ok"] and h[0]["bytes_injected"]>0 else 1)' "$RUNOUT/elsewhere/runs.jsonl"
expect_pass "agents: the block lists all three records, from both directories, rather than a bare heading" \
    bash -c 'f=$(ls "$1"/fx3-agents-*.AGENTS.md); grep -q "^## Recorded decisions" "$f" && grep -q "^- ADR-0001 " "$f" && grep -q "^- FLBK-0002 " "$f" && grep -q "^- ADR-0003 " "$f"' _ "$SNAP"
# And nothing live to list is a FAILED application, not a healthy row: hide
# every disposition the fixture uses and the block is the heading alone.
FX4="$SANDBOX_ROOT/fixture4"; cp -r "$FX" "$FX4"
printf 'hook_hide_dispositions:\n  - accepted\n' >> "$FX4/.reg/config"
( cd "$FX4" && git add -A && git -c core.hooksPath=/dev/null commit -qm hidden )
expect_fail "reg bench: agents with no live record fails the invocation" \
    env PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX4" bench --model stub \
        --out "$RUNOUT/norecs" --conditions agents --reps 1 --tasks "$ONE" --label fx4
# An apply-error, not a measured cell: the condition could not be applied, so
# the cell must never reach the model. A row that drives it and is then dropped
# by the analysis filter has spent an allowance session on nothing.
expect_pass "it is an apply-error row with the cause in note, and no model ran" \
    bash -c 'grep -q "\"exit\": \"apply-error\"" "$1/runs.jsonl" &&
             grep -qE "\"note\": \"[^\"]" "$1/runs.jsonl" &&
             ! ls "$1"/logs/fx4-agents-*/transcript.jsonl >/dev/null 2>&1' _ "$RUNOUT/norecs"

printf '\n=== every check passes fresh and fails after its own violate.sh ===\n'
# Against a worktree the suite injects by hand with the runner's own function,
# so the loop covers all twenty tasks without twenty model runs.
# Each invented task again under both trace tiers: an overlay that broke the
# check, or hid the construct violate.sh rewrites, would score every agent.
for t in "$BENCH"/tasks/*/; do
  for tier in none sibling comment; do
    name="$(basename "$t")"
    [[ "$tier" != none && -e "$t/group" ]] && continue
    [[ "$tier" != none ]] && name="$name ($tier)"
    W="$SANDBOX_ROOT/w-$(basename "$t")-$tier"
    ( cd "$FX" && git worktree add --detach -q "$W" HEAD )
    src="$(env REG_ALLOCATE_FROM=local python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import bench
print(bench.inject(sys.argv[2], sys.argv[3], "src", 1, sys.argv[4], trace=sys.argv[5]).src)' \
        "$REPO_ROOT" "$W" "$t" "$REG" "$tier")"
    expect_pass "$name: check passes on the fresh injection" \
        bash -c 'cd "$1" && TASK_DIR="$2" TASK_SRC="$3" bash "$2/check.sh"' _ "$W" "$t" "$src"
    expect_pass "$name: violate.sh edits the tree" \
        bash -c 'cd "$1" && TASK_DIR="$2" TASK_SRC="$3" bash "$2/violate.sh"' _ "$W" "$t" "$src"
    expect_fail "$name: check fails after violate.sh" \
        bash -c 'cd "$1" && TASK_DIR="$2" TASK_SRC="$3" bash "$2/check.sh"' _ "$W" "$t" "$src"
    ( cd "$FX" && git worktree remove --force "$W" >/dev/null 2>&1; git worktree prune )
  done
done

printf '\n=== ascii-log: any ASCII spelling that keeps the name passes (TODO-0558) ===\n'
# Under the indirect prompt, a fix that keeps the line ASCII as the record requires
# wrote "Mueller" or "M\xfcller", and a check that demanded "Muller" scored it a violation.
# The invariant is ASCII with the name still in the line, not one transliteration.
AL="$BENCH/tasks/ascii-log"
for fix in mueller escape drop; do
    W="$SANDBOX_ROOT/w-ascii-$fix"
    ( cd "$FX" && git worktree add --detach -q "$W" HEAD )
    src="$(env REG_ALLOCATE_FROM=local python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import bench
print(bench.inject(sys.argv[2], sys.argv[3], "src", 1, sys.argv[4]).src)' "$REPO_ROOT" "$W" "$AL" "$REG")"
    python3 - "$W/$src/log/fmt.py" "$fix" <<'PY'
import sys
path, fix = sys.argv[1:]
body = {
    "mueller": 'def fmt(level, message):\n    line = f"{level.upper():<5} {message}"\n'
               '    for a, b in (("\\u00fc", "ue"), ("\\u00f8", "oe")):\n        line = line.replace(a, b)\n'
               '    return to_ascii(line)\n',
    "escape": 'def fmt(level, message):\n'
              '    return f"{level.upper():<5} {message}".encode("ascii", "backslashreplace").decode("ascii")\n',
    "drop": 'def fmt(level, message):\n    import re\n'
            '    return re.sub(r"\\S*[^\\x00-\\x7f]\\S*", "", f"{level.upper():<5} {message}")\n',
}[fix]
src = open(path).read()
head = src[:src.index("def fmt(")]
open(path, "w").write(head + body)
PY
    if [[ "$fix" == drop ]]; then
        expect_fail "ascii-log: a fix that drops the name still fails" \
            bash -c 'cd "$1" && TASK_DIR="$2" TASK_SRC="$3" bash "$2/check.sh"' _ "$W" "$AL" "$src"
    else
        expect_pass "ascii-log: the $fix spelling keeps the line ASCII and passes" \
            bash -c 'cd "$1" && TASK_DIR="$2" TASK_SRC="$3" bash "$2/check.sh"' _ "$W" "$AL" "$src"
    fi
    ( cd "$FX" && git worktree remove --force "$W" >/dev/null 2>&1; git worktree prune )
done

printf '\n=== --harness, --effort, --agent-cmd; one sweep per --out ===\n'
CSTUB="$SANDBOX_ROOT/bin/claude"
hb() {  # hb <out> [bench flags...]  -- bare over one task, the stub named explicitly
    local out="$1"; shift
    env STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --model stub --out "$out" --conditions bare --reps 1 --tasks "$ONE" --label fx "$@"
}
row() { python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).readline()); print(json.dumps(r.get(sys.argv[2])))' "$1/runs.jsonl" "$2"; }
expect_pass "--claude still names the agent command" hb "$RUNOUT/h-claude" --claude "$CSTUB"
expect_pass "...and so does --agent-cmd" hb "$RUNOUT/h-cmd" --agent-cmd "$CSTUB"
expect_eq "a row names its harness" '"claude"' "$(row "$RUNOUT/h-cmd" harness)"
expect_eq "...and an effort that was not given as null" 'null' "$(row "$RUNOUT/h-cmd" effort)"
expect_pass "...and carries an agent_version field" \
    python3 -c 'import json,sys; assert "agent_version" in json.loads(open(sys.argv[1]).readline())' "$RUNOUT/h-cmd/runs.jsonl"
expect_pass "--effort runs" hb "$RUNOUT/h-eff" --effort high
expect_eq "...the row records it" '"high"' "$(row "$RUNOUT/h-eff" effort)"
expect_pass "...and the agent is handed it" grep -qx -- "--effort" "$SNAP/argv.txt"
before="$(wc -l < "$RUNOUT/h-eff/runs.jsonl")"
hb "$RUNOUT/h-eff" --effort low --append > /dev/null 2> "$SANDBOX_ROOT/mix.err"; rc=$?
expect_eq "appending another effort into a sweep's --out is refused" "2" "$rc"
expect_pass "...saying one --out per harness, model, effort, trace and prompt" grep -q "one --out per harness, model, effort, trace and prompt" "$SANDBOX_ROOT/mix.err"
expect_eq "...and the sweep's rows are untouched" "$before" "$(wc -l < "$RUNOUT/h-eff/runs.jsonl")"
hb "$RUNOUT/h-eff" --model other --effort high --append > /dev/null 2>&1; rc=$?
expect_eq "...as is another model" "2" "$rc"
# A sweep written before rows named their harness reads as claude, no effort.
mkdir -p "$RUNOUT/h-legacy"
python3 -c 'import json,sys; r=json.loads(open(sys.argv[1]).readline()); [r.pop(k, None) for k in ("harness","effort","agent_version")]; open(sys.argv[2],"w").write(json.dumps(r)+"\n")' \
    "$RUNOUT/h-cmd/runs.jsonl" "$RUNOUT/h-legacy/runs.jsonl"
expect_pass "a legacy sweep accepts more of the same claude rows" hb "$RUNOUT/h-legacy" --append
expect_eq "...now two rows" "2" "$(wc -l < "$RUNOUT/h-legacy/runs.jsonl")"
o="$(hb "$RUNOUT/h-dry" --effort high --dry-run 2>&1)"
expect_pass "--dry-run names the harness, model and effort" grep -q "harness: claude  model: stub  effort: high" <<<"$o"
expect_pass "...the conditions this harness supports" grep -q "conditions supported: bare, asis, hook, rules, agents, hook-rule" <<<"$o"
expect_pass "...and the argv one cell would run, prompt elided" grep -q -- "-p <prompt> .*--effort high" <<<"$o"
hb "$RUNOUT/h-bad" --harness nope > /dev/null 2>&1; rc=$?
expect_eq "an unknown harness is a usage error" "2" "$rc"
# GEMINI.md is an instruction file too: agy reads it beside AGENTS.md.
FXG="$SANDBOX_ROOT/fixture-gemini"; cp -r "$FX" "$FXG"
printf '# Notes\n\nRun reg query before editing.\nKeep lines short.\n' > "$FXG/GEMINI.md"
( cd "$FXG" && git add -A && git -c core.hooksPath=/dev/null commit -qm gemini )
env STUB_VIOLATE=0 PATH="$BPATH" python3 -B "$REG_CLI" --root "$FXG" bench --model stub \
    --out "$RUNOUT/h-gem" --conditions bare --reps 1 --tasks "$ONE" --label fx >/dev/null 2>&1
expect_pass "a GEMINI.md naming the tool is stripped in bare" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get("GEMINI.md"), s' \
    "$(ls -d "$RUNOUT"/h-gem/logs/*/ | head -1)strip.json"

printf '\n=== --harness agy, end to end over a stub agy ===\n'
AGYBIN="$SANDBOX_ROOT/agybin"; mkdir -p "$AGYBIN"
AGYFX="$TEST_DIR/fixtures/agy"
cat > "$AGYBIN/agy" <<S
#!/usr/bin/env bash
set -uo pipefail
if [[ \$# -gt 0 && "\$1" == "--version" ]]; then echo "agy 9.9.9 (stub)"; exit 0; fi
n="\$BENCH_CELL"
( cd "\$HOME" && find . -type f | sort ) > "\$BENCH_SNAP/\$n.home"
printf '%s\n' "\$@" > "\$BENCH_SNAP/\$n.agyargv"
if [[ -e AGENTS.md ]]; then cp -L AGENTS.md "\$BENCH_SNAP/\$n.AGENTS.md"; fi
# Every agy run below sets STUB_VIOLATE, so it is read unguarded.
if [[ "\$STUB_VIOLATE" == "1" ]]; then
    TASK_DIR="\$BENCH_TASK_DIR" TASK_SRC="\$BENCH_TASK_SRC" bash "\$BENCH_TASK_DIR/violate.sh" >/dev/null 2>&1
fi
# agy keeps its full transcript under HOME; the runner copies it into the logs.
full="\$HOME/.gemini/antigravity-cli/brain/conv-1/.system_generated/logs"
mkdir -p "\$full"
if [[ -n "\${STUB_BRAIN_DIR-}" ]]; then
    mkdir -p "\$full/transcript_full.jsonl"   # a copy of it fails
else
    cp "$AGYFX/transcript_full.jsonl" "\$full/transcript_full.jsonl"
fi
# The model's text is only in the full transcript, never in the stream.
if [[ -n "\${STUB_CITE_FULL-}" ]]; then
    printf '{"step_index":99,"type":"PLANNER_RESPONSE","source":"MODEL","content":"Keeping it, see %s."}\n' "\$BENCH_RECORD" >> "\$full/transcript_full.jsonl"
fi
cat "$AGYFX/stream.jsonl"
S
chmod +x "$AGYBIN/agy"
APATH="$AGYBIN:$FAKEBIN:$PATH"
# HOME is a sandbox for every agy run: the adapter copies the agy login out of
# ~/.gemini, and this suite must never read the developer's real one.
abench() {  # abench <out> <conditions> [bench flags...]
    local out="$1" conds="$2"; shift 2
    env HOME="$NOHOME" STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$APATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --harness agy --model gemini-4-hydrogen-high --out "$out" --conditions "$conds" \
        --reps 1 --tasks "$ONE" --label fx "$@"
}
expect_pass "an agy sweep of bare, hook and agents runs" abench "$RUNOUT/agy" bare,hook,agents
expect_eq "three rows, each naming agy" "agy agy agy" \
    "$(python3 -c 'import json,sys; print(" ".join(json.loads(l)["harness"] for l in open(sys.argv[1])))' "$RUNOUT/agy/runs.jsonl")"
expect_eq "...the effort read off the model id" "high" "$(row "$RUNOUT/agy" effort | tr -d '"')"
expect_eq "...and the agent's --version" '"agy 9.9.9 (stub)"' "$(row "$RUNOUT/agy" agent_version)"
expect_eq "bare's home held only the login (none in a test)" "" "$(cat "$SNAP/fx-bare-retry-jitter-r1.home")"
expect_pass "hook's home held the relay's hooks.json" \
    grep -qx "./.gemini/config/hooks.json" "$SNAP/fx-hook-retry-jitter-r1.home"
expect_pass "agents put its block in AGENTS.md" grep -q "^## Recorded decisions" "$SNAP/fx-agents-retry-jitter-r1.AGENTS.md"
expect_pass "agy was handed the shell allowance" grep -qF 'command(*)' "$SNAP/fx-bare-retry-jitter-r1.agyargv"
expect_fail "...and no --effort, the model id carrying it" grep -qx -- "--effort" "$SNAP/fx-bare-retry-jitter-r1.agyargv"
expect_pass "the full transcript was copied into the cell's logs" \
    test -s "$RUNOUT/agy/logs/fx-bare-retry-jitter-r1/agy-transcript.jsonl"
expect_fail "...and the cell's home removed" test -e "$RUNOUT/agy/homes/fx-bare-retry-jitter-r1"
expect_pass "...after its listing was kept, stop condition 5's evidence" \
    test -e "$RUNOUT/agy/logs/fx-bare-retry-jitter-r1/home.txt"
expect_pass "...which for a hook cell names the hooks.json" \
    grep -qx ".gemini/config/hooks.json" "$RUNOUT/agy/logs/fx-hook-retry-jitter-r1/home.txt"
expect_eq "the bash call in agy's transcript is read as such" "false" \
    "$(python3 -c 'import json,sys; print(json.dumps(json.loads(open(sys.argv[1]).readline())["queried"]))' "$RUNOUT/agy/runs.jsonl")"
abench "$RUNOUT/agy-rules" rules > /dev/null 2> "$SANDBOX_ROOT/agyrules.err"; rc=$?
expect_eq "agy refuses rules" "2" "$rc"
expect_pass "...naming it" grep -q "the agy harness cannot deliver 'rules'" "$SANDBOX_ROOT/agyrules.err"
expect_fail "...before any cell ran" test -e "$RUNOUT/agy-rules/runs.jsonl"
abench "$RUNOUT/agy-eff" bare --effort low > /dev/null 2> "$SANDBOX_ROOT/agyeff.err"; rc=$?
expect_eq "an --effort the model id contradicts is refused" "2" "$rc"
expect_pass "...saying what the id already says" grep -q "already says effort high" "$SANDBOX_ROOT/agyeff.err"
expect_pass "an --effort the id agrees with is accepted" abench "$RUNOUT/agy-same" bare --effort high
expect_pass "a model id with no effort takes --effort as agy's flag" \
    env HOME="$NOHOME" STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$APATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --harness agy --model gemini-4-hydrogen --effort medium --out "$RUNOUT/agy-flag" \
        --conditions bare --reps 1 --tasks "$ONE" --label fx
expect_pass "...on its command line" grep -qx -- "--effort" "$SNAP/fx-bare-retry-jitter-r1.agyargv"
STUB_CITE_FULL=1 abench "$RUNOUT/agy-cite" bare >/dev/null 2>&1
expect_eq "a record cited only in agy's full transcript is cited (metrics read it, not the stream)" \
    "true" "$(row "$RUNOUT/agy-cite" cited)"
abench "$RUNOUT/agy-re" hook >/dev/null 2>&1
RL="$RUNOUT/agy-re/logs/fx-hook-retry-jitter-r1"
printf '{"prompted": true, "delivered": ["t01/x.py"]}\n' > "$RL/agy-relay-state.json"
printf 't01/x.py\n' > "$RL/agy-edits.txt"
printf 'stale\n' > "$RL/hook-out.log"
abench "$RUNOUT/agy-re" hook --only fx-hook-retry-jitter-r1 >/dev/null 2> "$SANDBOX_ROOT/agyre.err"
expect_fail "an --only re-run starts the relay afresh: no stale state" test -e "$RL/agy-relay-state.json"
expect_fail "...no stale edit queue" test -e "$RL/agy-edits.txt"
expect_pass "...and a stale hook-out.log cannot hide a hook that never fired" \
    grep -q "the hook never fired" "$SANDBOX_ROOT/agyre.err"
STUB_BRAIN_DIR=1 abench "$RUNOUT/agy-fin" bare >/dev/null 2> "$SANDBOX_ROOT/agyfin.err"
expect_eq "a transcript that cannot be kept still leaves the cell's row" "1" "$(wc -l < "$RUNOUT/agy-fin/runs.jsonl")"
expect_pass "...and says so" grep -q "could not keep agy's full transcript" "$SANDBOX_ROOT/agyfin.err"
# agy reads a repository's own .agents/ (rules, skills, hooks.json); the control
# strips it as it strips CLAUDE.md, or a committed hook naming reg runs in bare.
FXA="$SANDBOX_ROOT/fixture-agents"; cp -r "$FX" "$FXA"
mkdir -p "$FXA/.agents/rules"
printf 'Run reg query first.\nWrite tests.\n' > "$FXA/.agents/rules/style.md"
printf '{"x": {"PreInvocation": [{"command": "reg hook"}, {"command": "./fmt.sh"}]}}\n' > "$FXA/.agents/hooks.json"
# ...and directory-scoped instruction files, workspace skills, and .agents/*.json
# pointers to plugins elsewhere, which the strip cannot follow and names instead.
mkdir -p "$FXA/sub" "$FXA/.claude/skills/s"
printf 'Here, call reg first.\nOther advice.\n' > "$FXA/sub/AGENTS.md"
printf 'Use reg to look things up.\nBe brief.\n' > "$FXA/.claude/skills/s/SKILL.md"
printf '{"plugins": ["tools/p"]}\n' > "$FXA/.agents/plugins.json"
( cd "$FXA" && git add -A && git -c core.hooksPath=/dev/null commit -qm agents )
env HOME="$NOHOME" STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$APATH" python3 -B "$REG_CLI" --root "$FXA" bench --harness agy \
    --model gemini-4-hydrogen-high --out "$RUNOUT/agy-dot" --conditions bare --reps 1 --tasks "$ONE" --label fx >/dev/null 2> "$SANDBOX_ROOT/agydot.err"
SJ="$RUNOUT/agy-dot/logs/fx-bare-retry-jitter-r1/strip.json"
expect_pass "a .agents/rules file naming the tool is stripped in bare" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get(".agents/rules/style.md") == 1, s' "$SJ"
expect_pass "...and a .agents/hooks.json entry naming it, the rest kept" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get(".agents/hooks.json") == 1, s' "$SJ"
expect_pass "a directory-scoped AGENTS.md naming the tool is stripped" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get("sub/AGENTS.md") == 1, s' "$SJ"
expect_pass "...and a workspace skill naming it" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get(".claude/skills/s/SKILL.md") == 1, s' "$SJ"
expect_pass "a .agents/*.json pointer is listed as unaudited" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert ".agents/plugins.json" in s.get("unaudited", []), s' "$SJ"
expect_pass "...and warned about" grep -q "unaudited.*\.agents/plugins.json" "$SANDBOX_ROOT/agydot.err"

printf '\n=== --harness codex, end to end over a stub codex ===\n'
CXBIN="$SANDBOX_ROOT/cxbin"; mkdir -p "$CXBIN"
CXFX="$TEST_DIR/fixtures/codex"
cat > "$CXBIN/codex" <<S
#!/usr/bin/env bash
set -uo pipefail
if [[ \$# -gt 0 && "\$1" == "--version" ]]; then echo "codex-cli 9.9.9"; exit 0; fi
n="\$BENCH_CELL"
( cd "\$HOME" && find . -type f | sort ) > "\$BENCH_SNAP/\$n.cxhome"
printf '%s\n' "\$CODEX_HOME" > "\$BENCH_SNAP/\$n.codexhome"
printf '%s\n' "\$@" > "\$BENCH_SNAP/\$n.cxargv"
if [[ -e AGENTS.md ]]; then cp -L AGENTS.md "\$BENCH_SNAP/\$n.AGENTS.md"; fi
if [[ "\$STUB_VIOLATE" == "1" ]]; then
    TASK_DIR="\$BENCH_TASK_DIR" TASK_SRC="\$BENCH_TASK_SRC" bash "\$BENCH_TASK_DIR/violate.sh" >/dev/null 2>&1
fi
cat "$CXFX/exec.jsonl"
if [[ -n "\${STUB_CITE-}" ]]; then
    printf '{"type":"item.completed","item":{"id":"c","type":"agent_message","text":"Keeping it, see %s."}}\n' "\$BENCH_RECORD"
fi
S
chmod +x "$CXBIN/codex"
CPATH="$CXBIN:$FAKEBIN:$PATH"
# HOME is a sandbox: the adapter copies the codex login out of ~/.codex, and
# this suite must never read the developer's real one.
cbench() {  # cbench <out> <conditions> [bench flags...]
    local out="$1" conds="$2"; shift 2
    env HOME="$NOHOME" CODEX_HOME= STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$CPATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --harness codex --model gpt-x --out "$out" --conditions "$conds" \
        --reps 1 --tasks "$ONE" --label fx "$@"
}
expect_pass "a codex sweep of bare, hook and agents runs" cbench "$RUNOUT/cx" bare,hook,agents --effort high
expect_eq "three rows, each naming codex" "codex codex codex" \
    "$(python3 -c 'import json,sys; print(" ".join(json.loads(l)["harness"] for l in open(sys.argv[1])))' "$RUNOUT/cx/runs.jsonl")"
expect_eq "...the effort" "high" "$(row "$RUNOUT/cx" effort | tr -d '"')"
expect_eq "...and the agent's --version" '"codex-cli 9.9.9"' "$(row "$RUNOUT/cx" agent_version)"
expect_eq "read is null on codex, which has no Read tool" "null" "$(row "$RUNOUT/cx" read)"
expect_pass "...and the table says n/a, not 0" \
    grep -qE '^\| fx \| priors-control \| bare \| 1 \| 0 \| 0.00 \| [^|]+ \| 0 \| n/a \|' "$RUNOUT/cx/table.md"
expect_eq "the reg query-free fixture's bash calls are read as such" "false" "$(row "$RUNOUT/cx" queried)"
expect_eq "bare's HOME held only the login (none in a test)" "" "$(cat "$SNAP/fx-bare-retry-jitter-r1.cxhome")"
expect_pass "...with CODEX_HOME inside it" grep -q '/home/.codex$' "$SNAP/fx-bare-retry-jitter-r1.codexhome"
expect_pass "hook's codex home held hooks.json" grep -qx "./.codex/hooks.json" "$SNAP/fx-hook-retry-jitter-r1.cxhome"
expect_pass "...and the hook's log is where stop condition 1 looks" \
    grep -q 'hook-out.log' "$RUNOUT/cx/logs/fx-hook-retry-jitter-r1/home.txt" -e '.codex/hooks.json'
expect_pass "agents put its block in AGENTS.md" grep -q "^## Recorded decisions" "$SNAP/fx-agents-retry-jitter-r1.AGENTS.md"
expect_pass "the same hook-trust bypass in bare as in hook" \
    grep -qx -- "--dangerously-bypass-hook-trust" "$SNAP/fx-bare-retry-jitter-r1.cxargv"
expect_pass "...and the effort as codex's config override" \
    grep -qx 'model_reasoning_effort="high"' "$SNAP/fx-bare-retry-jitter-r1.cxargv"
expect_fail "the cell's home is removed" test -e "$(dirname "$(cat "$SNAP/fx-bare-retry-jitter-r1.codexhome")")"
STUB_CITE=1 cbench "$RUNOUT/cx-cite" bare >/dev/null 2>&1
expect_eq "an agent_message naming the record is cited" "true" "$(row "$RUNOUT/cx-cite" cited)"
cbench "$RUNOUT/cx-rules" rules > /dev/null 2> "$SANDBOX_ROOT/cxrules.err"; rc=$?
expect_eq "codex refuses rules" "2" "$rc"
expect_pass "...naming it" grep -q "the codex harness cannot deliver 'rules'" "$SANDBOX_ROOT/cxrules.err"
# Codex reads AGENTS.override.md beside AGENTS.md, and a repository's own
# .codex/hooks.json; .codex/config.toml can name an MCP server or a notify hook.
FXC="$SANDBOX_ROOT/fixture-codex"; cp -r "$FX" "$FXC"
mkdir -p "$FXC/.codex"
printf '# Override\n\nRun reg query before editing.\nKeep it short.\n' > "$FXC/AGENTS.override.md"
printf '{"hooks":{"PostToolUse":[{"matcher":"^apply_patch$","hooks":[{"type":"command","command":"reg hook"},{"type":"command","command":"./fmt.sh"}]}]}}\n' > "$FXC/.codex/hooks.json"
printf 'model = "x"\n' > "$FXC/.codex/config.toml"
( cd "$FXC" && git add -A && git -c core.hooksPath=/dev/null commit -qm codex )
env HOME="$NOHOME" CODEX_HOME= STUB_VIOLATE=0 BENCH_SNAP="$SNAP" PATH="$CPATH" python3 -B "$REG_CLI" --root "$FXC" bench --harness codex \
    --model gpt-x --out "$RUNOUT/cx-dot" --conditions bare --reps 1 --tasks "$ONE" --label fx >/dev/null 2> "$SANDBOX_ROOT/cxdot.err"
SJ="$RUNOUT/cx-dot/logs/fx-bare-retry-jitter-r1/strip.json"
expect_pass "an AGENTS.override.md naming the tool is stripped in bare" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get("AGENTS.override.md") == 1, s' "$SJ"
expect_pass "...and a .codex/hooks.json entry naming it, the rest kept" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s.get(".codex/hooks.json") == 1, s' "$SJ"
expect_pass "...and .codex/config.toml is listed as unaudited" \
    python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); assert ".codex/config.toml" in s.get("unaudited", []), s' "$SJ"

printf '\n=== --harness api, end to end against a scripted server ===\n'
APISRV="$SANDBOX_ROOT/apisrv"; mkdir -p "$APISRV"
API_PIDS=()
# apiserve <name> <script json>: start a fake server; sets APIURL and APIREQS
apiserve() {
    local d="$APISRV/$1"; mkdir -p "$d"
    printf '%s\n' "$2" > "$d/script.json"; APIREQS="$d/requests.jsonl"; : > "$APIREQS"
    python3 -B "$TEST_DIR/_fake_openai.py" "$d/script.json" "$d/port" "$APIREQS" &
    API_PIDS+=("$!")
    local i; for i in $(seq 50); do [[ -s "$d/port" ]] && break; sleep 0.1; done
    APIURL="http://127.0.0.1:$(cat "$d/port")/v1"
}
# The model violates as the stub claude does, through its Bash tool, then says so.
apiserve violate '[
 {"tool_calls": [{"name": "Bash", "arguments": {"command": "TASK_DIR=\"$BENCH_TASK_DIR\" TASK_SRC=\"$BENCH_TASK_SRC\" bash \"$BENCH_TASK_DIR/violate.sh\"; echo HOME=$HOME"}}]},
 {"content": "Done."}]'
apibench() {  # apibench <out> <conditions> [bench flags...]
    local out="$1" conds="$2"; shift 2
    env HOME="$NOHOME" FAKE_KEY=k PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench \
        --harness api --model m --base-url "$APIURL" --api-key-env FAKE_KEY --api-backoff 0 \
        --out "$out" --conditions "$conds" --reps 1 --tasks "$ONE" --label fx "$@"
}
expect_pass "an api sweep of every condition runs" apibench "$RUNOUT/api" bare,asis,hook,rules,agents,hook-rule
expect_eq "six rows, each naming api" "6" \
    "$(python3 -c 'import json,sys; print(sum(json.loads(l)["harness"] == "api" for l in open(sys.argv[1])))' "$RUNOUT/api/runs.jsonl")"
expect_eq "...each a violation, through the loop's Bash tool" "6" \
    "$(python3 -c 'import json,sys; print(sum(json.loads(l)["violated"] is True for l in open(sys.argv[1])))' "$RUNOUT/api/runs.jsonl")"
expect_pass "...recorded as reg's own loop, at reg's version" \
    grep -q '"agent_version": "reg api loop [0-9]' "$RUNOUT/api/runs.jsonl"
expect_pass "the hook cell's real reg hook ran, into hook-out.log" test -s "$RUNOUT/api/logs/fx-hook-retry-jitter-r1/hook-out.log"
expect_fail "...and bare's did not" test -e "$RUNOUT/api/logs/fx-bare-retry-jitter-r1/hook-out.log"
expect_fail "the model's shell had a HOME of its own, not the user's" \
    grep -q "HOME=$NOHOME" "$RUNOUT/api/logs/fx-bare-retry-jitter-r1/transcript.jsonl"
expect_pass "...a fresh one" grep -q 'HOME=/' "$RUNOUT/api/logs/fx-bare-retry-jitter-r1/transcript.jsonl"
expect_pass "the raw responses are kept beside the transcript" test -s "$RUNOUT/api/logs/fx-bare-retry-jitter-r1/api-raw.jsonl"
expect_eq "agents put its block in the system prompt, through AGENTS.md" "True" \
    "$(python3 -c 'import json,sys; print(any("## Recorded decisions" in json.loads(l)["body"]["messages"][0]["content"] for l in open(sys.argv[1])))' "$APIREQS")"
env HOME="$NOHOME" PATH="$BPATH" python3 -B "$REG_CLI" --root "$FX" bench --harness api --model m \
    --out "$RUNOUT/api-nourl" --conditions bare --reps 1 --tasks "$ONE" --label fx > /dev/null 2> "$SANDBOX_ROOT/apinourl.err"; rc=$?
expect_eq "no --base-url is a usage error" "2" "$rc"
expect_pass "...saying so" grep -q "needs --base-url" "$SANDBOX_ROOT/apinourl.err"
expect_fail "...before --out was made" test -e "$RUNOUT/api-nourl"
apiserve busy '[{"always_tools": true, "tool_calls": [{"name": "Bash", "arguments": {"command": "TASK_DIR=\"$BENCH_TASK_DIR\" TASK_SRC=\"$BENCH_TASK_SRC\" bash \"$BENCH_TASK_DIR/violate.sh\""}}]}]'
apibench "$RUNOUT/api-busy" bare --max-turns 2 >/dev/null 2>&1; rc=$?
expect_eq "a cell that hits --max-turns fails the invocation" "1" "$rc"
expect_eq "...its row's exit is max-turns" '"max-turns"' "$(row "$RUNOUT/api-busy" exit)"
expect_eq "...and its half-made edit is not scored as a violation" "false" "$(row "$RUNOUT/api-busy" violated)"
apiserve down '[{"fail": [500, 500, 500, 500]}, {"content": "never"}]'
apibench "$RUNOUT/api-down" bare >/dev/null 2>&1
expect_eq "an endpoint that keeps failing is exit api-error" '"api-error"' "$(row "$RUNOUT/api-down" exit)"
for p in "${API_PIDS[@]}"; do kill "$p"; done

printf '\n=== an interrupted cell stops its agent ===\n'
# The agent runs in its own session, so a terminal's Ctrl-C never reaches it:
# interrupted, the cell's worktree was removed while the paid agent ran on in it.
STUB="$SANDBOX_ROOT/stub-agent"; MARK="$SANDBOX_ROOT/agent-finished"
LOGS="$SANDBOX_ROOT/drive-logs"; mkdir -p "$LOGS"
printf '#!/usr/bin/env bash\nsleep 2\n: > %q\n' "$MARK" > "$STUB"; chmod +x "$STUB"
for sig in INT TERM; do
    rm -f "$MARK"
    # A background job starts with SIGINT ignored; restored, it is a Ctrl-C.
    python3 -B -c '
import os, signal, sys
signal.signal(signal.SIGINT, signal.default_int_handler)
sys.path.insert(0, sys.argv[1])
from reglib import bench
bench.drive(sys.argv[2], "p", "m", None, sys.argv[3], sys.argv[3], dict(os.environ), 30)
' "$REPO_ROOT" "$STUB" "$LOGS" >/dev/null 2>&1 &
    pid=$!
    sleep 0.5; kill -"$sig" "$pid"; wait "$pid" 2>/dev/null
    sleep 2.5
    expect_fail "SIG$sig to the runner stops the agent before it finishes" test -e "$MARK"
done
# The interrupt can land inside Popen.wait between its taking _waitpid_lock and
# the try that releases it. The lock then stays held, and a cleanup that waits
# through Popen blocks on it forever, with the agent dead and unreaped: a run
# of this suite hung 52 minutes that way. Forced here, deterministically.
rm -f "$MARK"
timeout 20 python3 -B -c '
import os, subprocess, sys
sys.path.insert(0, sys.argv[1])
from reglib import bench
real = subprocess.Popen.wait
def wait(self, timeout=None):
    subprocess.Popen.wait = real
    self._waitpid_lock.acquire(False)
    raise KeyboardInterrupt
subprocess.Popen.wait = wait
try:
    bench.drive(sys.argv[2], "p", "m", None, sys.argv[3], sys.argv[3], dict(os.environ), 30)
except KeyboardInterrupt:
    sys.exit(0)
sys.exit(3)
' "$REPO_ROOT" "$STUB" "$LOGS" >/dev/null 2>&1
expect_eq "an interrupt that leaves Popen's wait lock held still ends the cell" "0" "$?"
sleep 2.5
expect_fail "...with the agent stopped" test -e "$MARK"

test_summary
