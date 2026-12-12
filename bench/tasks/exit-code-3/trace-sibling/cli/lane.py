"""Release lane wrapper."""


def next_action(status: int, attempt: int) -> str:
    if status == 0:
        return "done"
    if status == 3:
        return "stop"
    if status == 1 and attempt < 40:
        return "retry"
    return "fail"
