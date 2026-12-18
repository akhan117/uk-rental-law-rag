"""Register and resolve digest-checked local Ollama model references."""
import argparse
import os

import httpx

from track_run import client_for, experiment_for

MODEL = "raglaw-ollama"


def digest(model):
    url = os.getenv("OLLAMA_URL", "http://localhost:11434").rstrip("/")
    response = httpx.get(f"{url}/api/tags", timeout=5)
    response.raise_for_status()
    for entry in response.json()["models"]:
        if entry["name"] == model:
            return entry["digest"]
    raise SystemExit(f"Ollama model {model!r} is missing. Pull or restore that exact model first.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_subparsers(dest="action", required=True)
    action.add_parser("register").add_argument("model")
    action.add_parser("promote").add_argument("version")
    action.add_parser("resolve")
    args = parser.parse_args()
    directory = os.environ["RAG_MLFLOW_DIR"]
    client = client_for(directory)
    if args.action == "register":
        from mlflow.exceptions import MlflowException

        ref = {"model": args.model, "digest": digest(args.model)}
        try:
            client.create_registered_model(MODEL)
        except MlflowException as exc:
            if exc.error_code != "RESOURCE_ALREADY_EXISTS":
                raise
        run = client.create_run(experiment_for(client, "RagLaw model registry", directory))
        client.log_dict(run.info.run_id, ref, "ollama-reference.json")
        version = client.create_model_version(MODEL, run.info.artifact_uri + "/ollama-reference.json",
                                              run_id=run.info.run_id, tags=ref)
        client.set_terminated(run.info.run_id)
        print(version.version)
    else:
        version = (client.get_model_version(MODEL, args.version) if args.action == "promote"
                   else client.get_model_version_by_alias(MODEL, "active"))
        model = version.tags["model"]
        if digest(model) != version.tags["digest"]:
            raise SystemExit(f"Ollama tag {model!r} has changed since registration.")
        if args.action == "promote":
            client.set_registered_model_alias(MODEL, "active", version.version)
        print(model)


if __name__ == "__main__":
    main()
