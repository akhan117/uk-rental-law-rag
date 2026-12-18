#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python_bin="${PYTHON_BIN:-python}"
"$python_bin" -m ruff check .
"$python_bin" -m pytest -o addopts= -q
npm --prefix frontend test
"$python_bin" -m compileall -q backend ingestion eval scripts
node --check frontend/app.js
