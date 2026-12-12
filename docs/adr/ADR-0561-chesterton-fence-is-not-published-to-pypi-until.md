---
id: ADR-0561
kind: decision
title: chesterton-fence is not published to PyPI until the repository holds no content from the repositories the benchmark ran in
disposition: superseded
reason: A PyPI upload makes the wheel, the full source archive and the README public for good, and an uploaded version cannot be replaced. So nothing is published, and there is no publish workflow, until the maintainer decides to publish. The benchmark material keeps only run metadata about the repositories it ran in (ADR-0562).
reopen_when: The maintainer decides to publish to PyPI.
superseded_by: ADR-0569
supersedes:
  - ADR-0560
affects:
  - pyproject.toml
  - bench/PREREGISTRATION.md
created: 2026-12-07
updated: 2026-12-12
---

Decided by the maintainer on 2026-12-07.

To publish later: add back the .github/workflows/publish.yml that ADR-0560 describes, check the pending publisher on pypi.org (project chesterton-fence, owner telharrar, repository chesterton, workflow publish.yml, environment pypi), and rerun or cut a release. Removing the pending publisher meanwhile means no upload can succeed even if a workflow returns by mistake.
