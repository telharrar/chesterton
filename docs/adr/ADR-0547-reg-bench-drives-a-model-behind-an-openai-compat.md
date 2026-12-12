---
id: ADR-0547
kind: decision
title: reg bench drives a model behind an OpenAI-compatible API with its own stdlib loop, Claude-named tools confined to the cell, and every condition delivered by the loop
disposition: accepted
reason: A model with no agent of its own needs a loop to be benchmarked. Stdlib keeps reg's core dependency-free (ADR-0528). Tools named as Claude Code's keep events and prompts the same across harnesses, and the loop delivers hook and rules itself, emulating path rules once each, so all six conditions run.
reopen_when: The loop grows a feature a benchmark subject does not need, a third-party SDK is imported for it, or an api row is compared with another harness's as the same agent rather than the same model.
affects:
  - reglib/harness/api.py
  - reglib/harness/api_loop.py
  - tests/test_reg_bench_api.sh
  - tests/_fake_openai.py
symbols:
  - reglib/harness/api.py::ApiHarness
created: 2026-11-23
---

Built 2026-11-23 as 0.17.0, the last of the four harnesses in the design. Exits: 3 is max-turns and 4 is api-error (three retries of a 429, 5xx or network error; any other 4xx at once), both errors, never verdicts: a half-made edit is not scored. The key is read once and removed from the environment, so the model's shell never sees it, and requests and raw responses are logged without it. Each cell's shell gets an empty HOME and no BASH_ENV, ENV or ZDOTDIR. Tested against a scripted local server, tests/_fake_openai.py.
