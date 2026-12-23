# RagLaw QA report

- **Scope:** FULL pass, Release 1 AC1-AC20, Release 2 AC21-AC32 (AC33 deferred, skipped)
- **Commit tested:** 04b74c8 (local main, tree clean before and after; nothing pushed)
- **Date:** 2026-12-18
- **Overall: FAIL.** Not release-ready. 4 criteria failed (AC12, AC16, AC17, AC21), 6 could not be independently verified (BLOCKED), the rest passed.

## What was run
- `scripts/check.sh` with `PYTHON_BIN=venv/Scripts/python`: exit 0. ruff clean, 140 Python tests, 4 frontend tests, compile and syntax checks.
- App started on the real backend (uvicorn, Ollama qwen3:4b, Chroma, 408 chunks) on port 8765. Four API questions, the streaming endpoint, invalid input, and the web UI in a browser.
- Retrieval-only gate against `eval/baseline_retrieval.json` and `eval/thresholds.json`, on Chroma and on native PostgreSQL 17 + pgvector (fresh scratch database, dropped afterwards).
- Full 62-question generation gate (local qwen3:4b).
- Refresh job twice on a clean database; MLflow tracking and model registry register/promote/rollback (MLflow 3.5.1 installed into a temp folder, not the repo venv; registry in a temp folder).
- `eval/benchmark.py --n 30` against the running app.
- Secret scan of tracked files; repo root check.
- Reviewed, not re-run: Grafana screenshot, vLLM/Ollama load-test JSON, Kubernetes manifest.

## Not run
- Clean Windows 11 / macOS installs and the real launcher (would install into the user's LOCALAPPDATA).
- Docker Desktop is stopped, kubectl is not on this shell's PATH: no Grafana, kind or rollout re-run.
- vLLM in WSL, LangGraph (not installed), hosted/Groq/Gemini (no live hosted calls), remote CI.
- Mobile width and keyboard checks (no responsive CSS rules found; not visually tested). Cross-user access not applicable (no accounts).

## Release 1
| AC | Result | Evidence |
|---|---|---|
| AC1 | BLOCKED | Needs clean Windows/macOS machines. Launcher smoke tests pass (AC19) but are not an install. |
| AC2 | BLOCKED | App needed over 25 s from cold python start to `/ready`; the double-click path was not run. |
| AC3 | BLOCKED | Only unit tests exercised (pass); real failed-start repair not run. |
| AC4 | BLOCKED | 13 setup_wizard tests pass; real Fast/Private switch not run. |
| AC5 | PASS | No key patterns in tracked files, app log or UI; `.env` ignored, only `.env.example` tracked. Postgres password not in repo. |
| AC6 | PASS (note) | All sections present in UI and API. One answer returned an empty uncertainties field (UI shows "None identified"). |
| AC7 | PASS | `unsupported_citations` empty on all answers; every citation appeared in returned sources; verify tests pass. |
| AC8 | PASS | Capital-of-France, Scotland and pre-generation stops: 14/14 out-of-scope abstained, 0 model calls. |
| AC9 | PASS | "Law as of 2026-10-08" in every response and UI. |
| AC10 | PASS | Section 21 question flagged as repealed; stale-law check 1/1. |
| AC11 | PASS | Case citations (e.g. [2013] EWCA Civ 669) were in retrieved sources; hallucination flags 2/30, within the 15% gate. |
| AC12 | **FAIL** | See Finding 1. |
| AC13 | PASS | Notice shown in UI, API and footer. |
| AC14 | PASS | Retrieval gate passes: recall 25/30, 14/14 out-of-scope stopped, 7/7 answerable not over-gated. |
| AC15 | PASS | Full gate: citation 22/30, hallucination 2/30, OOS 14/14, stale-law 1/1, adversarial 5/5; "All gated metrics within bounds". |
| AC16 | **FAIL** | See Finding 2. Fast-mode figures and cost not measured (Groq 403). |
| AC17 | **FAIL** | See Finding 3. Lint and tests pass locally; remote CI not run. |
| AC18 | PASS | 4 frontend tests (answer, abstain, provider error, connection error) pass; UI also checked live. |
| AC19 | PASS | `tests/test_launcher.py` passes within the 140. |
| AC20 | PASS | No PDF or personal file at the repo root or tracked. |

## Release 2
| AC | Result | Evidence |
|---|---|---|
| AC21 | **FAIL** | Depends on AC12 and AC16, both failing. Groq 403 is documented as diagnosed (network denial); not re-tested. |
| AC22 | PASS | Chroma is the default (app ran without the setting). Setting `RAG_PGVECTOR_DSN` switched retrieval to pgvector; gate passed. |
| AC23 | PASS | Tables `raglaw_source_versions` (version, source_retrieved_on, effective_on, imported_at) and `raglaw_chunks` created by the migration. |
| AC24 | PASS | First refresh: 408 imported; second: 0 imported, 0 removed; 408 rows. Test file in suite passes. |
| AC25 | PASS | pgvector retrieval gate passes on my run (25/30, 14/14, 7/7), same result as Chroma. Latency figures are the builder's (Chroma 61/114 ms, pgvector 215/382 ms); not re-measured by me. |
| AC26 | PASS (note) | MLflow run recorded model, prompt digest, corpus digest, git sha, recall, latency. Retrieval-only runs record no cost (stated in README). Cost for generation runs not checked. |
| AC27 | BLOCKED | Screenshot reviewed (latency panel has data, errors panel "No data", tokens panel present). Docker stopped, so no live re-run. |
| AC28 | PASS | Registered two versions, promoted 2 (resolved qwen3.5:4b), rolled back to 1 (resolved qwen3:4b), promoting a missing version errors cleanly. |
| AC29 | BLOCKED | Eight result files present and consistent with README (30/16 requests, 0 errors). vLLM in WSL not re-run. |
| AC30 | NOT ATTEMPTED | Conditional criterion; README states it was not attempted. Not counted as a pass. |
| AC31 | BLOCKED | `langgraph` not installed; no LangGraph test in the 140. README results are scripted replays only; live comparison failed (Gemini 400/429). |
| AC32 | BLOCKED | Manifest has readiness/liveness probes and maxUnavailable 0. No cluster re-run. Builder reports 2 of 149 probe requests failed, so not strictly zero-downtime; `:next` is the same build. |

## Findings
**1. AC12, high: an answer cites a source that does not support its claim.**
- Repro: start the app, ask "Can my landlord keep my deposit for normal wear and tear?" (Standard mode, local qwen3:4b).
- Expected: each claim backed by the quote shown with it.
- Actual: "No, landlords cannot keep deposits for normal wear and tear" is attached to Housing Act 2004 s.213(7), which only says a deposit must be money. The sources list also includes two unrelated repair/gas-safety cases ([2016] UKSC 40, [2020] EWCA Civ 760). Uncertainties read "None identified". One sample, but the README admits the guard does not cover every unsupported inference and only four hosted answers were reviewed.

**2. AC16, medium: local speed misses the target.**
- Repro: start the app, wait for `/ready`, run `python eval/benchmark.py --url http://127.0.0.1:8765 --n 30`.
- Expected: p50 about 10 s, p95 under 15 s.
- Actual: p50 17.6 s, p95 24.8 s, 3.4 answers/min, 0 errors. GPU was 86 °C, probably throttled; the builder's own best run was p50 9.66 s, p95 18.72 s, also over 15 s. Full gate run: 9.6 / 23.1 s.

**3. AC17, low: README test count is wrong.**
- Repro: `PYTHON_BIN=venv/Scripts/python bash scripts/check.sh`; open README.md line 107.
- Expected: README count matches the real count.
- Actual: README says 135 Python cases, pytest reports 140. The commit named "Update README test count" earlier set it to 100.

**4. Docs, low:** README "Local tooling" section still says the tools were "set up but not yet used for measurements", contradicting the measurements section below it. The AC25 result files record 362 chunks while the live corpus has 408.

**5. Observation, low:** `frontend/style.css` has no `@media` rules; mobile layout was not checked.

## Summary
Core Release 1 behaviour works on the real backend: grounded answers with citations, correct abstention, repeal flagging, both retrieval and generation gates pass without changes to thresholds. The weak spots are claim-level support (AC12), local speed (AC16) and a stale README number. About a third of the criteria still need clean machines, Docker/WSL or LangGraph installed and cannot be called passed.

---

# Targeted retest: AC12 and AC17

- **Scope:** AC12, AC17 and Finding 4 only. Not a full pass, so this says nothing about release readiness.
- **Commit tested:** 0492ef0 (code identical to 93e7123). **Date:** 2026-12-23. **Skill used:** ai-testing.
- **Setup:** real backend, Standard mode, local Ollama qwen3:4b, Chroma, 408 chunks, answer cache off so repeats are real. No hosted calls.
- **Result: AC12 FAIL, AC17 PASS (local), Finding 4 resolved.** AC16 stays parked, so AC21 stays FAIL.

| Item | Result | Evidence |
|---|---|---|
| AC12 | **FAIL** | The original question is fixed. Rewordings and nearby deposit questions still attach claims to law that does not support them. See R1-R3. |
| AC17 | PASS | `check.sh` exit 0: 142 Python and 4 frontend tests. README line 107 says 142 and 4. Remote CI not checked. |
| Finding 4 | Resolved | The "not yet used" text is gone. README now explains 362 parsed / 357 indexed (legislation only) against 408 in the full corpus. |

## AC12 questions asked (27 requests)
| Question | Runs | Judgement |
|---|---|---|
| Can my landlord keep my deposit for normal wear and tear? | 3 | Supported. One source, Sch. 10 para. 4A(5), no cases |
| Can the landlord deduct from my deposit for fair wear and tear? | 1 | Supported, same answer |
| Is my landlord allowed to withhold part of my deposit for ordinary wear and tear? | 1 | Supported, same answer |
| Original question, case-law filter on | 1 | Abstained, correct |
| can my landlord keep my deposit for normal wear & tear | 3 | 2 unsupported (s.213(7)), 1 abstained |
| My landlord wants to keep my deposit because of normal wear and tear. Is that allowed? | 2 | 1 unsupported (s.213(7)), 1 abstained |
| Can my landlord charge me for normal wear and tear? | 2 | 2 unsupported (Housing Act 1988 s.1(1A), Protection from Eviction Act s.1(3C)), no quotes |
| Can my landlord keep my deposit for wear and tear at the end of the tenancy? | 1 | Unsupported, and says the opposite |
| Can my landlord take money out of my deposit for worn carpets? | 2 | 2 abstained |
| Can a landlord make deposit deductions for fair wear and tear? | 2 | 2 abstained |
| How long does my landlord have to return my deposit? | 3 | 2 wrong, 1 supported but does not answer the question |
| What can I do if my landlord did not protect my deposit? | 1 | First claim supported; second carries the wrong quote (s.214(5)) |
| Can my landlord keep my deposit for damage I caused? | 1 | No quotes; s.214(5) is irrelevant |
| Does my landlord have to protect my deposit in a scheme? | 1 | Right answer, but cites s.212, which does not impose that duty; no quotes |
| Can my landlord keep my deposit for unpaid rent? | 1 | Abstained |
| What must a landlord keep in repair under section 11...? | 2 | Supported, s.11(1) only |

Wear-and-tear rewordings that miss the fixed pattern: 12 runs, 6 unsupported, 6 abstained, 0 correct.

## Findings
**R1. AC12, high: the fix matches one sentence shape, so small rewordings fail as before.**
- Repro: Standard mode, ask "can my landlord keep my deposit for normal wear & tear" (`&` for "and").
- Expected: the supported Sch. 10 para. 4A(5) answer, or an abstention.
- Actual: "a landlord cannot retain the deposit for normal wear and tear" is quoted to s.213(7) ("...a deposit which consists of property other than money"). [2016] UKSC 40 and [2020] EWCA Civ 760 are back in the sources.
- Cause: `backend/deposit_evidence.py` returns a prewritten answer when the whole question matches one pattern. The model is not called (0.0 s). Everything else takes the old path. This is also why the exact question is identical every time: it does not show that the model's grounding improved.

**R2. AC12, high: a rewording gets the opposite legal answer.**
- Repro: ask "Can my landlord keep my deposit for wear and tear at the end of the tenancy?" (one run).
- Expected: wear and tear is excluded, or an abstention.
- Actual: "The law allows landlords to retain deposits for wear and tear after the tenancy ends if they have followed proper procedures for deposit protection as required by section 213". Not supported by any source shown.

**R3. AC12, high: wrong deadline for returning a deposit.**
- Repro: ask "How long does my landlord have to return my deposit?" (wrong in 2 of 3 runs).
- Expected: the deposit-return rule, or an abstention.
- Actual: "30 days from when they receive your deposit to return it", quoted to s.213(3), which is the deadline for complying with the scheme's initial requirements. `unsupported_citations` was empty, so the citation check did not catch it.

**R4. New, medium: `/ready` stays 503 if Ollama starts after the app.**
- Repro: stop Ollama, start the app, then start Ollama. `/ready` was still 503 80 s later; restarting the app fixed it in 18 s.
- Expected: readiness recovers when the model becomes available.
- Actual: the model is checked once at startup (`main.py` lifespan). Not checked against the launcher or Kubernetes.

**R5. Observation, low:** the prewritten answer never says yes or no, and does not mention that para. 4A covers absent or unresponsive landlords and tenants. It does say it does not know whether the procedure applies.

**R6. Observation, low:** at least 6 of the 27 requests abstained with "the model returned an incomplete answer". Safe, but these users get no help.

## Regression check
- No regression found. R1-R3 run on code this fix did not change, so they are most likely existing faults, but the old commit was not re-run to prove it.
- Of the 62 gate questions, none matches the deposit pattern and only the section 11 question touches the changed code; it was supported in 2 of 2 runs. The gate therefore does not test the deposit fix. The move from 2/30 to 3/30 is probably run-to-run variation, not proven.

## Not tested
Full 62-question and retrieval gates (builder's results not re-run), agent mode, streaming, web UI, pgvector, hosted models, remote CI, AC16, and every other criterion.
