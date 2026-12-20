"""Shared P1 product configuration and private runner event restrictions (no secrets)."""
import json
import pathlib
import re
import sys
CONFIG = json.loads((pathlib.Path(__file__).resolve().parents[1] / "ios/p1-build.json").read_bytes())
REPO = "DH-M/AI-EnglishStudio"


def authorized_event(env, event, *, package=False):
    if (env.get("GITHUB_ACTIONS"), env.get("RUNNER_OS"), env.get("RUNNER_ENVIRONMENT"),
        env.get("GITHUB_REPOSITORY"), env.get("GITHUB_JOB")) != (
            "true", "macOS", "github-hosted", REPO, "simulator"):
        return False
    repo = event.get("repository") or {}
    if repo.get("full_name") != REPO or repo.get("private") is not True:
        return False
    name, ref = env.get("GITHUB_EVENT_NAME"), env.get("GITHUB_REF", "")
    branches = CONFIG["approvedBranches"]
    if name == "pull_request":
        pr = event.get("pull_request") or {}
        head, base = pr.get("head") or {}, pr.get("base") or {}
        return (not package and bool(re.fullmatch(r"refs/pull/[1-9]\d*/merge", ref))
                and (head.get("repo") or {}).get("full_name") == REPO
                and (base.get("repo") or {}).get("full_name") == REPO and base.get("ref") in branches)
    if name not in ("push", "workflow_dispatch") or ref not in {"refs/heads/" + b for b in branches}:
        return False
    if not package:
        return True
    if ref != CONFIG["candidateRef"]:
        return False
    if name == "push":
        return CONFIG["candidateMarker"] in (event.get("head_commit") or {}).get("message", "").lower()
    return (event.get("inputs") or {}).get("unsigned_ipa") in (True, "true")


if __name__ == "__main__":
    key, = sys.argv[1:]
    value = CONFIG[key]
    if not isinstance(value, str):
        raise SystemExit("not a string setting")
    print(value)
