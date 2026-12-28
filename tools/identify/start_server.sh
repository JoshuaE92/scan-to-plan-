#!/bin/bash
# Mac: starts Qwen for the app. Keep it open while you use the app.
cd "$(dirname "$0")"
LAB="${QWEN_LAB:-$HOME/Projects/scan-to-plan-lab}"
exec caffeinate -i "$LAB/.venv/bin/python" qwen_server.py
