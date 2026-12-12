"""Render one report section."""


def render(title, rows):
    lines = [title, "-" * len(title)]
    lines += [f"  {r}" for r in rows]
    return "\n".join(lines) + "\n\n"
