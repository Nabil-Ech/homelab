#!/usr/bin/env bash
# Start the demo page: http://127.0.0.1:8080  (first run creates a Python virtual env with FastAPI)
cd "$(dirname "$0")"
[ -x .venv/bin/uvicorn ] || { python3 -m venv .venv && .venv/bin/pip install -q fastapi "uvicorn[standard]" pyyaml; }
exec .venv/bin/uvicorn server:app --host 127.0.0.1 --port "${PORT:-8080}"
