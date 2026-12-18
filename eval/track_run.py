"""Local MLflow tracking with a SQLite database and local artifacts."""
import hashlib
import json
from pathlib import Path


def client_for(directory):
    from mlflow import MlflowClient

    root = Path(directory).resolve()
    root.mkdir(parents=True, exist_ok=True)
    return MlflowClient(tracking_uri=f"sqlite:///{(root / 'tracking.db').as_posix()}")


def experiment_for(client, name, directory):
    from mlflow.exceptions import MlflowException

    experiment = client.get_experiment_by_name(name)
    if experiment is not None:
        return experiment.experiment_id
    try:
        return client.create_experiment(name, artifact_location=(Path(directory).resolve() / "artifacts").as_uri())
    except MlflowException as exc:
        if exc.error_code != "RESOURCE_ALREADY_EXISTS":
            raise
        return client.get_experiment_by_name(name).experiment_id


def log_eval(directory, payload, chunks, cfg, failures=None):
    client = client_for(directory)
    experiment = experiment_for(client, "RagLaw evaluation", directory)
    root = Path(__file__).resolve().parents[1]
    prompt_sources = [root / "backend" / name for name in
                      ("generate.py", "agent.py", "query_understanding.py")]
    prompt = hashlib.sha256(b"\0".join(path.read_bytes() for path in prompt_sources))
    encoded = json.dumps(chunks, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    run = client.create_run(experiment, tags={
        "mlflow.runName": f"{payload['provider']}/{payload['model']} ({payload['mode']})",
        "raglaw.gate": "failed" if failures else ("passed" if failures == [] else "not run"),
    })
    run_id = run.info.run_id
    try:
        params = {
            "provider": payload["provider"], "model": payload["model"], "mode": payload["mode"],
            "git_sha": payload["git_sha"], "prompt_sha256": prompt.hexdigest(),
            "corpus_sha256": hashlib.sha256(encoded).hexdigest(),
            "retrieval_only": payload["retrieval_only"],
        }
        for key, value in params.items():
            client.log_param(run_id, key, value)
        summary = payload["summary"]
        for key, value in summary.items():
            if isinstance(value, dict):
                value = value["rate"]
            if isinstance(value, (float, int)):
                client.log_metric(run_id, key, value)
        generated = [row for row in payload["results"] if row.get("llm_calls", 0)]
        if generated:
            if cfg.is_ollama or cfg.price_in_per_m or cfg.price_out_per_m:
                total = sum(row["tokens_in"] * cfg.price_in_per_m + row["tokens_out"] * cfg.price_out_per_m
                            for row in generated) / 1e6
                client.log_metric(run_id, "list_price_usd_per_generated_request", total / len(generated))
                client.set_tag(run_id, "raglaw.cost_basis", "configured token rates, excludes hardware")
            else:
                client.set_tag(run_id, "raglaw.cost_basis", "hosted rates unspecified")
        client.log_dict(run_id, payload, "eval.json")
        for path in prompt_sources:
            client.log_artifact(run_id, str(path), "prompt-sources")
    except Exception:
        client.set_terminated(run_id, status="FAILED")
        raise
    client.set_terminated(run_id)
    return run_id
