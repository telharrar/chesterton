---
id: ASMP-0113
kind: assumption
title: A version is two or more dotted numeric components, anywhere in the output
disposition: accepted
reason: It is what lets a tool that prints no version be reported as no-version-in-output rather than handed a number, and a sweep of 1776 binaries found no declared-tool shape it reads wrongly
reopen_when: A declared tool prints a version that the first dotted run of its output does not contain, or one with no dot at all.
check: out=$(bash tests/test_reg_tools_scan.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'the version regex carries no word boundaries' <<<"$out"; }
affects:
  - reglib/tools.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_scan.sh
symbols:
  - reglib/tools.py::normalize_version
created: 2026-08-30
updated: 2026-11-22
---

`_VERSION_RE` is `(\d+\.\d+(?:\.\d+)*)`: the first run of two-or-more dot-separated numeric
components, wherever it appears.

**No position anchor**: tools put their version after their name, in parentheses, or on line three.

**No word boundaries.** The original `\b(\d+\.\d+(?:\.\d+)*)\b` corrupted silently: the leading
`\b` cannot match inside `v22.22.3`, so it read `22.3`; the trailing one cannot fall inside
`1.9.15p5`, so it backtracked to `1.9`, with no cause reported.

Measured before removing both: across 1776 `/usr/bin` binaries answering `--version`, 62 results
differed, **zero** lost a version, and 48 were corrections of these two shapes (`zstd v1.5.5` had
read `5.5`). Among installed declared tools, node and sudo were corrected and none regressed. The
other 14 turn a failed `--version` (usage, traceback) into a number; the boundaries never guarded
that, producing 13 spurious numbers from error text in the same sample.

**What is assumed:** a version has at least two dotted numeric components. That is the whole
guard, and why a tool printing none gets `no-version-in-output`: `capture()` refuses it, writing
nothing, since a version is the capture directory's name, until `version_cmd` or `version_re` is
fixed. Widening to an undotted run would quietly end that refusal. A tool that versions itself `7`
falsifies it.

**One residue.** `1.9.15p5` reads `1.9.15`, a real and different sudo release, repaired per tool
with a `version_re`. A redundant `version_re` is not harmless: it claims the default cannot read
the tool, and the next reader believes it.
