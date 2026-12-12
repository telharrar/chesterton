"""Flasher manifest entries."""


def entry(version: tuple) -> str:
    return "%d.%d.%d" % version
