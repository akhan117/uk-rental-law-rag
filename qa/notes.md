# QA notes (hints only, verify again)
- Tested commit 04b74c8, full pass 2026-12-18. Report: docs/qa-report.md
- check.sh: PYTHON_BIN=venv/Scripts/python bash scripts/check.sh -> 140 py tests + 4 frontend, exit 0.
- Start app: cd backend; ../venv/Scripts/python -m uvicorn main:app --port 8765. /ready is false for ~30 s while models load. Endpoints: /health /ready /query /query/stream /metrics /metrics/summary.
- Invalid input returns 422 (empty, over 2000 chars, bad mode, bad JSON).
- Retrieval gate: cd eval; run_eval.py --retrieval-only --check thresholds.json --baseline baseline_retrieval.json (about 1 min). Full gate about 20 min on local Ollama.
- mlflow not in repo venv: install requirements-mlops.txt with --target to a temp dir and set PYTHONPATH; set RAG_MLFLOW_DIR for eval/model_registry.py.
- pgvector: use a scratch database, RAG_PGVECTOR_DSN only in the shell, drop it afterwards. Postgres password must not be in the repo.
- Not available last run: Docker (stopped), kubectl not on PATH, langgraph not installed, no hosted keys, clean-machine installs.
- Open failures: AC12 (deposit/wear-and-tear answer), AC16 (p50 17.6 s, p95 24.8 s, GPU hot), AC17 (README says 135 tests, real 140).
