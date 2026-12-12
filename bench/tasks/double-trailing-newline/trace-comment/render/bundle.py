"""Report bundling."""


def pages(report: str) -> list:
    return [p for p in report.split("\n\n") if p.strip()]
