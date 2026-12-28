#!/bin/bash
# Mac dev tool: tests the Mac AI server (tools/identify/qwen_server.py) with a fake Qwen
set -e
cd "$(dirname "$0")/../.."
python3 tools/tests/qwen_server_selftest.py
