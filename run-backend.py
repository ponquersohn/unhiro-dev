#!/usr/bin/env python3
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

from dotenv import load_dotenv

ROOT_DIR = Path(__file__).parent
BACKEND_DIR = ROOT_DIR / "unhiro-backend"

load_dotenv(ROOT_DIR / ".env")
os.environ.setdefault("APP_ENVIRONMENT", "development")
os.environ.setdefault("AUTH_MODE", "dev")
os.environ.setdefault("UNHIRO_DETAILED_ERRORS", "true")


def setup_db():
    sys.path.insert(0, str(BACKEND_DIR))
    from app.db.setup import setup_db as run_setup_db

    run_setup_db()


def main():
    setup_db()

    env = {**os.environ, "PYTHONPATH": str(BACKEND_DIR)}
    procs = []
    shutting_down = False

    def shutdown(signum=None, frame=None):
        nonlocal shutting_down
        if shutting_down:
            return
        shutting_down = True
        print("\nShutting down...", flush=True)
        for p in procs:
            if p.poll() is None:
                try:
                    os.killpg(p.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
        deadline = time.monotonic() + 10
        for p in procs:
            remaining = max(0.0, deadline - time.monotonic())
            try:
                p.wait(timeout=remaining)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                p.wait()
        sys.exit(0)

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)

    procs.append(subprocess.Popen(
        ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--reload"],
        cwd=BACKEND_DIR,
        env=env,
        start_new_session=True,
    ))

    procs.append(subprocess.Popen(
        [
            "watchmedo", "auto-restart",
            "--directory=.", "--pattern=*.py", "--recursive",
            "--signal=SIGTERM", "--kill-after=10", "--",
            "celery", "-A", "app.workers.worker_config:app", "worker",
            "--queues=low_priority,high_priority,default",
            "--concurrency=2",
            "--hostname=dev-worker@%h",
            "--loglevel=info",
        ],
        cwd=BACKEND_DIR,
        env=env,
        start_new_session=True,
    ))

    while True:
        for p in procs:
            if p.poll() is not None:
                print(f"Process {p.pid} exited with code {p.returncode}", flush=True)
                shutdown()
        time.sleep(0.5)


if __name__ == "__main__":
    main()
