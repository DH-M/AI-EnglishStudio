"""Shared P1 configuration and exact repository/runner authorization (no secrets)."""
import json
import pathlib
import re
import sys
CONFIG = json.loads((pathlib.Path(__file__).resolve().parents[1] / "ios/p1-build.json").read_bytes())
REPO = "DH-M/AI-EnglishStudio"


def repository_visibility(repo):
    """Only the exact repository may use P4.2 public/private mode; reject internal or ambiguous metadata."""
    if not isinstance(repo, dict) or repo.get("full_name") != REPO or type(repo.get("id")) is not int or repo["id"] != CONFIG["repositoryId"]:
        return None
    if type(repo.get("private")) is not bool:
        return None
    visible = "private" if repo["private"] else "public"
    return visible if repo.get("visibility") == visible else None


def p42_mode(env, event):
    """Fail closed for all integration events, including legacy commit markers."""
    if env.get("GITHUB_REF") == "refs/heads/codex/p43-offline-speaking":
        from phase15_ci import dispatch_mode
        return dispatch_mode(env,event)
    repo = event.get("repository") or {}
    if (env.get("GITHUB_ACTIONS"), env.get("RUNNER_ENVIRONMENT"),
        env.get("GITHUB_REPOSITORY"), env.get("GITHUB_EVENT_NAME"),
        env.get("GITHUB_REF"), env.get("GITHUB_WORKFLOW_REF")) != (
            "true", "github-hosted", REPO, "workflow_dispatch", CONFIG["candidateRef"],
            REPO + "/" + CONFIG["buildWorkflow"] + "@" + CONFIG["candidateRef"]):
        return None
    if repository_visibility(repo) is None or env.get("GITHUB_REPOSITORY_ID") != str(CONFIG["repositoryId"]):
        return None
    sha = env.get("GITHUB_SHA", "")
    if not re.fullmatch("[0-9a-f]{40}", sha) or env.get("GITHUB_WORKFLOW_SHA") != sha:
        return None
    if (env.get("GITHUB_ACTOR", "").casefold() != CONFIG["buildOwner"].casefold() or
            env.get("GITHUB_TRIGGERING_ACTOR", "").casefold() != CONFIG["buildOwner"].casefold() or
            env.get("GITHUB_RUN_ATTEMPT") != "1"):
        return None
    inputs = event.get("inputs") or {}
    if inputs.get("expected_sha") != sha or inputs.get("confirm_free_quota") not in (True, "true"):
        return None
    runner = inputs.get("mac_runner")
    if runner not in CONFIG["macRunners"]:
        return None
    mode = inputs.get("build_mode")
    run = inputs.get("verification_run_id", "")
    if mode not in CONFIG["buildModes"] + CONFIG["supplementalModes"] or not isinstance(run, str):
        return None
    if mode in CONFIG["supplementalModes"] and not (
            repository_visibility(repo) == "public" and repo.get("fork") is False and runner == "macos-15-intel"
            and env.get("GITHUB_ACTOR_ID") == env.get("GITHUB_REPOSITORY_OWNER_ID") == "62165304"):
        return None
    if mode == "candidate":
        if not re.fullmatch("[1-9][0-9]{0,19}", run): return None
    elif mode == "experience":
        # Owner's explicit post-review choice. A plain Full run ID is NOT a focused approval.
        if not re.fullmatch("reviewed-focused:[1-9][0-9]{0,19}", run): return None
    elif run != "":
        return None
    job, os_name = env.get("GITHUB_JOB"), env.get("RUNNER_OS")
    if (job, os_name) not in {("preflight", "Linux"), (mode, "macOS")}:
        return None
    if env.get("RUNNER_ARCH") != ("X64" if job == "preflight" else CONFIG["macRunners"][runner]):
        return None
    return mode


def authorized_event(env, event, *, package=False):
    if env.get("GITHUB_REF") == CONFIG["candidateRef"]:
        mode = p42_mode(env, event)
        if package:
            return mode == "candidate" and env.get("GITHUB_JOB") == "candidate"
        return mode == "full" and env.get("GITHUB_JOB") == "full"
    # Historical workflows run their own branch's pinned copy of this script.
    # Preserve read-only legacy simulator/PR checks in this integration checkout,
    # but never permit a historical branch to package the P4.2 candidate.
    if package or (env.get("GITHUB_ACTIONS"), env.get("RUNNER_OS"), env.get("RUNNER_ENVIRONMENT"),
        env.get("GITHUB_REPOSITORY"), env.get("GITHUB_JOB")) != (
            "true", "macOS", "github-hosted", REPO, "simulator"):
        return False
    repo = event.get("repository") or {}
    if repo.get("full_name") != REPO or repo.get("private") is not True:
        return False
    name, ref = env.get("GITHUB_EVENT_NAME"), env.get("GITHUB_REF", "")
    branches = [b for b in CONFIG["approvedBranches"] if "refs/heads/" + b != CONFIG["candidateRef"]]
    if name == "pull_request":
        pr = event.get("pull_request") or {}
        head, base = pr.get("head") or {}, pr.get("base") or {}
        return (bool(re.fullmatch(r"refs/pull/[1-9]\d*/merge", ref))
                and (head.get("repo") or {}).get("full_name") == REPO
                and (base.get("repo") or {}).get("full_name") == REPO and base.get("ref") in branches)
    return name in ("push", "workflow_dispatch") and ref in {"refs/heads/" + b for b in branches}


if __name__ == "__main__":
    key, = sys.argv[1:]
    value = CONFIG[key]
    if not isinstance(value, str):
        raise SystemExit("not a string setting")
    print(value)
