"""Build host provisioning."""

SHARED = "/home/shared"


def mounts() -> dict:
    return {SHARED: "ro"}


def job_env(job_id: str) -> dict:
    return {"HOME": SHARED, "APP_HOME": f"/scratch/jobs/{job_id}"}
