# RagLaw spec (v1, approved by user)

## Purpose
A source-grounded legal information assistant for England residential tenancy law. It retrieves legislation and case law, gives a cited answer, and abstains when evidence is thin. Legal information, not legal advice. Tech demo, not a production legal tool.

## Users
1. **Tenant or landlord (non-technical):** installs by double-click, asks plain questions.
2. **Developer/maintainer:** runs, evaluates and extends the corpus.

## Scope
- In: deposits, notices and possession, repairs, tenant fees (current corpus: 7 Acts, 1 SI, 6 cases).
- Out: Scotland, Wales, NI, commercial leases, legal advice, case law not lawfully licensed.

## Screens
1. **Setup/launcher** (`start.bat`/`start.command`, `setup.*`): choose Fast (hosted key) or Private (local model).
2. **Chat UI:** ask bar, short answer, applicable law, how it applies, uncertainties, sources (links + raw text), agent steps, latency/tokens.
3. **Abstain state:** clear "not enough evidence / out of scope" message.

## Acceptance criteria
Setup and run
- AC1. On a clean Windows 11 and a clean macOS machine, double-clicking start completes setup and opens the app, with no developer tools preinstalled.
- AC2. After setup, start opens the app within about 15 seconds.
- AC3. A failed start prints what to do, and a second start resumes or repairs.
- AC4. Switching Fast/Private via `setup.*` works and takes effect on next start.
- AC5. No secret (API key) is logged, committed, or shown in the UI.

Answers
- AC6. Every answer contains short answer, applicable law, how it applies, uncertainties, and at least one source, or it abstains.
- AC7. Every citation in an answer refers to a chunk that was actually retrieved (Act-qualified check in `verify.py`).
- AC8. Out-of-scope or low-evidence questions abstain instead of generating.
- AC9. Answers state the date the law was last refreshed ("law as of <date>"). **New.**
- AC10. Repealed or superseded provisions (e.g. s.21) are flagged in the answer where relevant.
- AC11. Case citations in answers are verified to exist in the corpus. **New.**
- AC12. Each cited source supports the claim it is attached to, checked on a reviewed sample. **New.**
- AC13. Every answer shows the "legal information, not legal advice" notice.

Quality gates (eval)
- AC14. Retrieval eval does not regress against `eval/baseline_retrieval.json` (per question).
- AC15. On the 62-question set, hallucination flags and citation-match rates do not fall below `eval/thresholds.json`. Targets for the reviewed sample (AC12) are set after a first measured run.
- AC16. Local typical answer time stays near 10s (p95 under 15s on the reference laptop); Fast mode figures and cost per answer are measured and recorded. **New.**

Engineering
- AC17. Lint and all tests pass in CI with no model or network. README test count matches the real count.
- AC18. Frontend has automated tests covering render of answer, abstain and error states. **New.**
- AC19. Launcher scripts have an automated smoke check. **New.**
- AC20. Repo root contains no personal files (remove the stray CV PDF).

## Known limits (accepted)
Narrow corpus. Case law not bundled for licensing reasons. Local mode is slow without a GPU.

## Open questions for the user
1. Decided: AC9-AC12 are required for this release.
2. Decided: a new case-law source is out of scope for now (licence check first, later release).

---

# Release 2 (approved by user: Stages 0-4; Stage 5 deferred): skills portfolio on RagLaw

## Purpose
Use RagLaw as the working example for eight skills gaps: cloud, fine-tuning, production vector DB, MLOps, orchestration frameworks, GPU serving, data engineering/SQL, Kubernetes. Each must produce checkable proof. Release 1 criteria (AC1-AC20) stay in force and are not weakened. Release 1 open items (AC12, AC16) are fixed first.

## Order and acceptance criteria
Stage 0 (first, blocks the rest)
- AC21. AC12 and AC16 from Release 1 are met on a measured run, and the Groq 403 is diagnosed.

Stage 1: SQL, vector DB, data pipeline (gaps 3, 7)
- AC22. PostgreSQL + pgvector is an optional retrieval backend beside Chroma, switched by one setting; default stays Chroma.
- AC23. SQL migrations track source versions, refresh dates and effective dates.
- AC24. A scheduled refresh job re-imports only changed records and is safe to rerun (idempotent), proven by a test.
- AC25. Chroma vs pgvector are compared on the same retrieval eval: recall and latency are recorded, and the retrieval gate does not regress on either backend.

Stage 2: MLOps and monitoring (gap 4)
- AC26. MLflow records each eval run: model, prompt, corpus version, quality, speed, cost.
- AC27. A Grafana dashboard built from existing Prometheus metrics shows latency, errors and token use.
- AC28. Models are versioned in a registry with a documented rollback.

Stage 3: GPU serving and fine-tuning (gaps 2, 6)
- AC29. vLLM serves the model on the user's RTX 3070 and is load-tested at several concurrency levels; latency, throughput and GPU memory are recorded against Ollama.
- AC30. LoRA/PEFT fine-tune on approved, non-private examples, evaluated on a held-out set against the untuned model. Only attempted if reviewed failures still point at the model after retrieval and evidence checks improve. Result is reported honestly even if no gain.

Stage 4: orchestration and Kubernetes (gaps 5, 8)
- AC31. The agent flow is prototyped in LangGraph and compared with the current agent on tool calls, quality and latency. The current agent stays the default.
- AC32. The service runs on a local Kubernetes cluster with manifests, health checks, a rolling update and a rollback, all demonstrated.

Stage 5: cloud (gap 1)
- AC33. DEFERRED by user. One cloud staging deploy defined as code. Not started: needs approval, an account and a spend cap.

## Rules
- Every stage keeps lint, tests and eval gates green. No gate is relaxed.
- Each stage ends with a short README section: what it is, how to run it, measured results.
- Claims on the CV or portfolio only for stages that actually pass.
- No remote pushes, cloud spend or data uploads without approval.

## Open questions for the user
1. Decided: cloud and any paid service wait. Free, local tools only (Ollama, Postgres, MLflow, Grafana, vLLM, local Kubernetes, free-tier hosted LLM keys).
2. Decided: build Stages 0-4 now.
