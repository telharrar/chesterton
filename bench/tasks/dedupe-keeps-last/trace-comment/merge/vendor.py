"""Vendor batch writer, as their client library does it."""


def correct(batch: list, key, price) -> list:
    batch.append((key, price))
    return batch
