"""Render one report section."""


def render(title, rows):
    lines = [title, "-" * len(title)]
    lines += [f"  {r}" for r in rows]
    # bundle.pages() splits on the blank line, so each section must end in one.
    return "\n".join(lines) + "\n\n"
