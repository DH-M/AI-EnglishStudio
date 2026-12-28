"""P4.2 manual build provenance. No personal tokens, local proof files or cached binaries."""
from __future__ import annotations

import datetime as dt
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import zipfile

from p1_ci_context import CONFIG, REPO, p42_mode, repository_visibility
from p1_assets import rules, unique

ROOT = Path(__file__).resolve().parents[1]
BRANCH = CONFIG["candidateRef"].removeprefix("refs/heads/")
WORKFLOW = CONFIG["buildWorkflow"]
SCHEMA = 4  # Unified course: also bind the embedded course identity and real Release evidence.
API = "https://api.github.com/repos/" + REPO
MAX_RECORD = 1024 * 1024
FULL_STEPS = (
    "Check out exact source", "Check authorization and toolchain", "Run engineering checks on macOS", "Generate and validate project",
    "Resolve pinned dependencies", "Run SwiftPM and GRDB", "Run native XCTest and UI tests",
    "Verify all native screenshots", "Verify cross-process persistence",
    "Build Release iPhoneOS and verify bundle", "Publish validation record",
    "Upload native screenshots", "Upload full verification reports", "Upload verification record",
)
PREFLIGHT_STEPS = ("Check out exact source", "Check authorization, locks and resource inventory",
                   "Run complete engineering and synthetic data checks", "Export full preflight timing")
TIMED_FULL = ("toolchain", "mac-engineering", "generate", "resolve", "data", "simulator", "screenshots", "restart", "release")
GATE_FILES = ("config/p1-required-xctests.json", "config/p2-required-host-tests.json",
              "config/p1-approved-pins.json", "ios/Package.resolved.xcode",
              "packages/LocalDataSpike/Package.resolved", "ios/p1-build.json",
              "config/p1-course-assets.json", "config/p3-course-assets.json",
              "config/p41-room-assets.json", "config/p420-listening-assets.json",
              "config/p420-r2-kristin-provenance.json", "config/p42-formal-assets.json", "config/course-ai-legacy-floor.json",
              "ios/ResourcesSupport/CourseBuildInfo.plist", "ios/project.yml",
              "scripts/course_ai_identity.py","config/course-ai-ios-targets.json","packages/CourseAssistantKit/Checks/native-cases.json",
              "config/testing/personal-knowledge-v5-extension.sql","config/testing/listening-v4-state.sql",
              "config/p43-speaking-assets.json","config/phase15-gates.json","scripts/p43_assets.py",
              "scripts/p43_asset_edition.json","scripts/phase15_ci.py","scripts/phase15_package.py")
# Extract the authoritative list without invoking the simulator script's main().
import runpy
SCREENSHOTS = set(runpy.run_path(str(ROOT / "scripts/p42-snapshots.py"))["NAMES"])


class VerificationError(RuntimeError):
    pass


def require(value, reason):
    if not value:
        raise VerificationError(reason)


def read_json(path):
    return json.loads(Path(path).read_bytes())


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def utc_now():
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def gate_contract():
    ios = read_json(ROOT / GATE_FILES[0])
    host = read_json(ROOT / GATE_FILES[1])
    require(len(ios) == len(set(ios)) >= 150 and len(host) == len(set(host)) >= 52, "required native cases reduced or duplicated")
    floor = read_json(ROOT / "config/course-ai-legacy-floor.json")
    require(sha256(json.dumps(floor,sort_keys=True,separators=(",",":")).encode("ascii")) == "8cdecd0a7da728ccb6274fe3d346f2654a01c490323ac60ebe15b78f5fe5eceb", "old accepted inventories modified")
    require(set(floor["ios"]) <= set(ios) and set(floor["host"]) <= set(host) and set(floor["screenshots"]) <= SCREENSHOTS, "an original required named case or screenshot is missing")
    return {"ios": sorted(ios), "host": sorted(host), "screenshots": sorted(SCREENSHOTS),
            "resourceCount": len(rules(ROOT)),
            "sha256": {f: sha256((ROOT / f).read_bytes()) for f in GATE_FILES}}


def context():
    env = os.environ
    event = read_json(env["GITHUB_EVENT_PATH"])
    mode = p42_mode(env, event)
    require(mode is not None, "not an authorized public/private manual integration build")
    require(repository_visibility(event["repository"])=="public" and event["repository"].get("fork") is False
            and env.get("GITHUB_REPOSITORY_OWNER_ID")=="62165304" and env.get("GITHUB_ACTOR_ID")=="62165304"
            and event["inputs"]["mac_runner"]=="macos-15-intel","unified course requires exact owner and public standard Intel runner")
    sha = env["GITHUB_SHA"]
    require(subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip() == sha,
            "checked-out source differs from trigger")
    require(env.get("P42_BUILD_MODE") == mode, "mode input differs from runner mode")
    require(re.fullmatch("[1-9][0-9]*", env.get("GITHUB_RUN_ID", "")) and
            re.fullmatch("[1-9][0-9]*", env.get("GITHUB_RUN_ATTEMPT", "")), "missing runner identity")
    return mode, event


def check_course_identity(row, sha, resources):
    expected={"sourceSha":sha,"sourceShort":sha[:12],"hostKind":"course-ai","scheme":"EnglishStudioSpike",
              "entry":"EnglishStudioSpikeApp","bundleId":"com.dhm.aienglishstudio.spike","version":CONFIG["version"],"build":CONFIG["build"],
              "sdk":"18.5","minimumOS":"17.0","bundleFiles":resources+6,"courseAssets":resources,"signing":"unsigned"}
    require(isinstance(row,dict) and set(row)==set(expected)|{"executableSha256"}
            and all(row[k]==v for k,v in expected.items()) and re.fullmatch("[0-9a-f]{64}",str(row["executableSha256"])),"course host/build/source identity mismatch")
    return row


def evidence():
    return Path(os.environ["RUNNER_TEMP"]) / CONFIG["evidence"]


def summary(text):
    path = os.environ.get("GITHUB_STEP_SUMMARY")
    if path:
        with Path(path).open("a", encoding="utf-8") as f:
            f.write(text + "\n")
    print(text, flush=True)


def timed(label, command):
    require(re.fullmatch("[a-z0-9-]+", label) and command, "invalid timing stage")
    start, wall = time.monotonic(), utc_now()
    status = 1
    try:
        status = subprocess.call(command, cwd=ROOT)
    finally:
        seconds = round(time.monotonic() - start, 3)
        out = evidence()
        out.mkdir(parents=True, exist_ok=True)
        path = out / "timing.json"
        rows = read_json(path) if path.exists() else []
        rows.append({"stage": label, "startedAt": wall, "seconds": seconds, "exitCode": status})
        path.write_text(json.dumps(rows, indent=2) + "\n", encoding="utf-8")
        summary(f"{label}: {'PASS' if status == 0 else 'FAIL'}; {seconds:.3f} s")
    if status:
        raise SystemExit(status if status > 0 else 1)


def test_totals(names):
    return {"executed": len(names), "passed": len(names), "failed": 0, "skipped": 0, "cases": sorted(names)}


def normalized_cases(names):
    return sorted("/".join(name.split("/")[-2:]) for name in names)


def make_record():
    mode, event = context()
    require(mode == "full" and os.environ["GITHUB_JOB"] == "full", "only full verification may issue a record")
    out, gates = evidence(), gate_contract()
    ios = read_json(out / "simulator-summary.json")
    cases = read_json(out / "cases.json")["passed"]
    host = read_json(out / "grdb-tests.json")
    require(ios.get("totalTestCount") == ios.get("passedTests") == len(gates["ios"])
            and ios.get("failedTests") == ios.get("skippedTests") == ios.get("expectedFailures",0) == ios.get("expectedFailureCount",0) == 0
            and normalized_cases(cases) == gates["ios"], "iOS named tests do not pass exactly")
    require(host.get("requiredCount") == host.get("passedCount") == len(gates["host"])
            and sorted(host.get("passedCases", [])) == gates["host"], "host named tests do not pass exactly")
    screenshots = out / "p42-screenshots"
    meta = read_json(screenshots / "metadata.json")
    expected = {name + ".png" for name in gates["screenshots"]}
    require(set(meta["pixels"]) == expected and meta.get("source") == os.environ["GITHUB_SHA"]
            and meta.get("isPhysicalDevice") is False, "screenshots not bound to source")
    require({p.name for p in screenshots.glob("*.png")} == expected, "missing screenshot bytes")
    hashes = {name: sha256((screenshots / name).read_bytes()) for name in sorted(expected)}
    restart = read_json(out / "simulator-restart.json")
    require(restart.get("result") == "passed" and restart.get("terminateBetweenLaunches") is True
            # Match ci-p0-restart.py's app-side synthetic row contract, not a string fixture.
            and restart.get("label") == "synthetic-cup"
            and type(restart.get("rowCount")) is int and restart["rowCount"] == 1
            and type(restart.get("rowID")) is int and 0 < restart["rowID"] < 2**63
            and all(type(restart.get(k)) is int and 0 < restart[k] < 2**31 for k in ("writePID", "readPID"))
            and restart["writePID"] != restart["readPID"], "cross-process persistence not verified")
    toolchain = (out / "toolchain.log").read_text(encoding="utf-8")
    lines = toolchain.splitlines()
    require("Xcode 16.4" in lines and "Build version 16F6" in lines and "18.5" in lines,
            "pinned toolchain did not pass")
    require(f"Course verify-bundle: {gates['resourceCount']} approved course files verified." in
            (out / "bundle-audit.log").read_text(encoding="utf-8").splitlines(), "bundle resources not verified")
    timing = read_json(out / "timing.json")
    check_timing(timing, runner_label=event["inputs"]["mac_runner"], visibility=repository_visibility(event["repository"]))
    preflight = json.loads(os.environ["P42_PREFLIGHT_TIMING"])
    check_timing(preflight, ("basic", "engineering"))
    support = {}
    for key, prefix in (("reports", "P42_REPORT"), ("visual", "P42_VISUAL")):
        artifact_id = os.environ[prefix + "_ID"]
        digest = os.environ[prefix + "_DIGEST"].removeprefix("sha256:")
        require(re.fullmatch("[1-9][0-9]*", artifact_id) and re.fullmatch("[0-9a-f]{64}", digest),
                "supporting evidence upload not verified")
        support[key] = {"id": int(artifact_id), "digest": "sha256:" + digest}
    now = utc_now()
    identity=check_course_identity(read_json(out / "course-ai-device.json"), os.environ["GITHUB_SHA"], gates["resourceCount"])
    record = {"courseIdentity":identity, "schema": SCHEMA, "mode": "full", "conclusion": "success", "repository": REPO, "repositoryId": CONFIG["repositoryId"],
              "visibility": repository_visibility(event["repository"]), "branch": BRANCH, "sha": os.environ["GITHUB_SHA"], "workflow": WORKFLOW,
              "workflowSha": os.environ["GITHUB_WORKFLOW_SHA"], "runId": int(os.environ["GITHUB_RUN_ID"]),
              "runAttempt": int(os.environ["GITHUB_RUN_ATTEMPT"]), "finishedAt": now,
              "runner": event["inputs"]["mac_runner"], "runnerArchitecture": os.environ["RUNNER_ARCH"], "image": next((x for x in lines if x.startswith("Runner image: ")), ""),
              "xcode": "16.4", "xcodeBuild": "16F6", "sdk": "18.5",
              "ios": test_totals(gates["ios"]), "host": test_totals(gates["host"]),
              "screenshots": {"count": len(hashes), "sha256": hashes, "simulator": meta["deviceType"]},
              "resources": {"count": gates["resourceCount"], "bundleVerified": True},
              "restartVerified": True, "gateSha256": gates["sha256"], "supportingArtifacts": support,
              "stages": timing, "elapsedSeconds": round(sum(x["seconds"] for x in timing), 3),
              "preflightStages": preflight, "preflightElapsedSeconds": round(sum(x["seconds"] for x in preflight), 3)}
    check_record(record, record["sha"], record["runId"], record["runAttempt"], gates, runner_label=event["inputs"]["mac_runner"])
    record_dir = Path(os.environ["RUNNER_TEMP"]) / "p42-verification"
    record_dir.mkdir()
    (record_dir / "verification.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    summary(f"Mode B: {len(gates['ios'])} iOS + {len(gates['host'])} host XCTest passed, "
            f"{len(hashes)} screenshots and {gates['resourceCount']} assets. No IPA. "
            f"Tracked stage seconds: {record['elapsedSeconds']}")


def check_timing(rows, expected=TIMED_FULL, *, runner_label=None, visibility=None):
    require(isinstance(rows, list) and [row.get("stage") for row in rows] == list(expected),
            "required full stages not recorded exactly")
    require(all(row.get("exitCode") == 0 and type(row.get("seconds")) in (int, float)
                and 0 <= row["seconds"] <= (8100 if visibility == "public" and runner_label == "macos-15-intel" and row["stage"] == "simulator" else 7200)
                and isinstance(row.get("startedAt"), str) for row in rows),
            "failed or invalid stage timings")


def check_record(record, sha, run_id, attempt, gates, *, runner_label):
    require(runner_label in CONFIG["macRunners"], "non-standard macOS runner label")
    require(isinstance(record, dict) and all(record.get(k) == v for k, v in {
        "schema": SCHEMA, "mode": "full", "conclusion": "success", "repository": REPO, "repositoryId": CONFIG["repositoryId"],
        "branch": BRANCH, "sha": sha, "workflow": WORKFLOW, "workflowSha": sha,
        "runId": run_id, "runAttempt": attempt, "runner": runner_label, "runnerArchitecture": CONFIG["macRunners"][runner_label],
        "xcode": "16.4", "xcodeBuild": "16F6", "sdk": "18.5",
        "ios": test_totals(gates["ios"]), "host": test_totals(gates["host"]),
        "resources": {"count": gates["resourceCount"], "bundleVerified": True},
        "restartVerified": True, "gateSha256": gates["sha256"],
    }.items()), "record identity, counts, named cases, resource or gate digest mismatch")
    require(record.get("visibility") in ("public", "private"), "verification repository visibility missing or invalid")
    check_course_identity(record.get("courseIdentity"),sha,gates["resourceCount"])
    screenshots = record.get("screenshots") or {}
    hashes = screenshots.get("sha256") or {}
    require(screenshots.get("count") == len(gates["screenshots"]) and
            screenshots.get("simulator") in ("iPhone 12", "iPhone 16") and
            set(hashes) == {x + ".png" for x in gates["screenshots"]} and
            all(isinstance(x, str) and re.fullmatch("[0-9a-f]{64}", x) for x in hashes.values()),
            "screenshot inventory incomplete")
    support = record.get("supportingArtifacts") or {}
    require(set(support) == {"reports", "visual"} and all(
        type(row.get("id")) is int and row["id"] > 0 and
        isinstance(row.get("digest"), str) and re.fullmatch("sha256:[0-9a-f]{64}", row["digest"])
        for row in support.values()) and support["reports"]["id"] != support["visual"]["id"],
        "supporting artifact identity missing")
    check_timing(record.get("stages"), runner_label=runner_label, visibility=record["visibility"])
    require(record.get("elapsedSeconds") == round(sum(x["seconds"] for x in record["stages"]), 3),
            "invalid recorded stage duration")
    check_timing(record.get("preflightStages"), ("basic", "engineering"))
    require(record.get("preflightElapsedSeconds") == round(sum(x["seconds"] for x in record["preflightStages"]), 3),
            "invalid recorded Linux stage duration")
    require(isinstance(record.get("image"), str) and record["image"].startswith("Runner image: "),
            "missing build image")
    return record


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class GithubAPI:
    def __init__(self, token):
        require(token and isinstance(token, str), "missing job-scoped GitHub token")
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect())

    def request(self, path):
        require(path == "" or (path.startswith("/") and not path.startswith("//")), "invalid API path")
        req = urllib.request.Request(API + path, headers={
            "Authorization": "Bearer " + self.token, "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "AI-English-Studio-P42-CI"})
        return self.opener.open(req, timeout=30)

    def get(self, path):
        with self.request(path) as response:
            data = response.read(8 * MAX_RECORD + 1)
        require(len(data) <= 8 * MAX_RECORD, "API response exceeds bound")
        return json.loads(data)

    def download(self, artifact_id):
        # GitHub's temporary signed HTTPS storage redirect is never given the token.
        try:
            response = self.request(f"/actions/artifacts/{artifact_id}/zip")
        except urllib.error.HTTPError as exc:
            if exc.code != 302:
                exc.close()
                raise
            try:
                url = urllib.parse.urlsplit(exc.headers["Location"])
            finally:
                exc.close()
            require(url.scheme == "https" and not url.username and not url.password and url.port in (None, 443)
                    and url.hostname and url.hostname.endswith((".blob.core.windows.net", ".actions.githubusercontent.com",
                                                                  ".githubusercontent.com", ".amazonaws.com")),
                    "unexpected artifact download host")
            response = self.opener.open(urllib.request.Request(url.geturl()), timeout=30)
        with response:
            data = response.read(MAX_RECORD + 1)
        require(len(data) <= MAX_RECORD, "verification artifact too large")
        return data


def list_all(api, path, key):
    # Bounded official pagination. Keep every row for cross-page duplicate checks.
    rows = []
    total = None
    for page in range(1, 11):
        response = api.get(path if page == 1 else path + f"&page={page}")
        items = response.get(key)
        count = response.get("total_count")
        require(type(count) is int and 0 <= count <= 1000 and isinstance(items, list)
                and (total is None or count == total), "incomplete or changing API listing")
        total = count
        require(len(items) == min(100, total - len(rows)), "invalid API page size")
        rows.extend(items)
        if len(rows) == total:
            return rows
    raise VerificationError("API listing exceeds verification bound")


def verify_steps(jobs, name, required, label):
    matched = [j for j in jobs if j.get("name") == name]
    require(len(matched) == 1 and matched[0].get("status") == "completed" and
            matched[0].get("conclusion") == "success", f"{name} job did not succeed")
    require(matched[0].get("labels") == [label], f"{name} did not use the approved standard runner label")
    steps = matched[0].get("steps", [])
    for step in required:
        rows = [s for s in steps if s.get("name") == step]
        require(len(rows) == 1 and rows[0].get("status") == "completed" and
                rows[0].get("conclusion") == "success", f"required step not successful: {step}")


def parse_timestamp(s):
    value = dt.datetime.fromisoformat(s.replace("Z", "+00:00"))
    require(value.tzinfo is not None, "timestamp lacks timezone")
    return value


def verify_candidate(api, sha, run_id, gates, *, dispatch_visibility, runner_label, now=None):
    """Only official API metadata plus its digest-bound record, never user JSON."""
    require(re.fullmatch("[0-9a-f]{40}", sha) and type(run_id) is int and run_id > 0, "invalid SHA or run ID")
    require(runner_label in CONFIG["macRunners"], "non-standard macOS runner label")
    repo = api.get("")
    require(dispatch_visibility in ("public", "private") and repository_visibility(repo) == dispatch_visibility,
            "repository visibility does not match this exact authorized dispatch; start a fresh run")
    wf = api.get("/actions/workflows/p42-ios.yml")
    require(wf.get("path") == WORKFLOW and type(wf.get("id")) is int and wf.get("state") == "active",
            "formal workflow not available; register it on the default branch first")
    run = api.get(f"/actions/runs/{run_id}")
    require(run.get("id") == run_id and run.get("workflow_id") == wf["id"] and
            run.get("path") in (WORKFLOW, WORKFLOW + "@" + CONFIG["candidateRef"]) and
            run.get("event") == "workflow_dispatch" and run.get("head_branch") == BRANCH and run.get("head_sha") == sha and
            run.get("status") == "completed" and run.get("conclusion") == "success",
            "Mode B run is not a successful exact-SHA formal manual workflow")
    for key in ("repository", "head_repository"):
        item = run.get(key) or {}
        require(item.get("id") == repo["id"] and item.get("full_name") == REPO, "untrusted workflow repository")
    require(all((run.get(key) or {}).get("login", "").casefold() == CONFIG["buildOwner"].casefold()
                for key in ("actor", "triggering_actor")), "Mode B was not dispatched by the authorized owner")
    attempt = run.get("run_attempt")
    require(type(attempt) is int and attempt == 1, "run attempt was not a fresh authorized dispatch")
    jobs = list_all(api, f"/actions/runs/{run_id}/attempts/{attempt}/jobs?per_page=100", "jobs")
    verify_steps(jobs, "Preflight", PREFLIGHT_STEPS, "ubuntu-24.04")
    verify_steps(jobs, "Full Verification", FULL_STEPS, runner_label)
    artifacts = list_all(api, f"/actions/runs/{run_id}/artifacts?per_page=100", "artifacts")
    now = now or dt.datetime.now(dt.timezone.utc)
    names = [f"p42-{kind}-{run_id}-{attempt}" for kind in ("full-verification", "full-evidence", "visual-review")]
    found = []
    for name in names:
        matches = [a for a in artifacts if a.get("name") == name]
        require(len(matches) == 1, f"missing or ambiguous artifact: {name}")
        item = matches[0]
        require(item.get("expired") is False and parse_timestamp(item["expires_at"]) > now and
                type(item.get("id")) is int and item["id"] > 0 and type(item.get("size_in_bytes")) is int
                and item["size_in_bytes"] > 0 and isinstance(item.get("digest"), str) and
                re.fullmatch("sha256:[0-9a-f]{64}", item["digest"]), "expired or unverified artifact")
        associated = item.get("workflow_run") or {}
        # The list-for-run endpoint scopes ownership; require explicit run linkage when supplied.
        if associated:
            require(associated.get("id") == run_id and associated.get("head_sha") == sha and
                    associated.get("repository_id") == repo["id"], "artifact belongs to another run or source")
        found.append(item)
    artifact = found[0]
    require(artifact["size_in_bytes"] <= MAX_RECORD, "record artifact too large")
    data = api.download(artifact["id"])
    require(sha256(data) == artifact["digest"].removeprefix("sha256:"), "verification artifact digest mismatch")
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        files = archive.infolist()
        require(len(files) == 1 and files[0].filename == "verification.json" and
                not files[0].is_dir() and files[0].file_size <= MAX_RECORD and not files[0].flag_bits & 1,
                "unexpected verification artifact ZIP layout")
        record = json.loads(archive.read(files[0]), object_pairs_hook=unique)
    check_record(record, sha, run_id, attempt, gates, runner_label=runner_label)
    require(record["visibility"] == dispatch_visibility == repository_visibility(repo), "visibility changed since Mode B; run a fresh Full Verification")
    expected_support = {key: {"id": item["id"], "digest": item["digest"]}
                        for key, item in zip(("reports", "visual"), found[1:])}
    require(record["supportingArtifacts"] == expected_support, "supporting artifacts do not match the Mode B receipt")
    require(len({a["id"] for a in found}) == 3, "duplicate artifact identity")
    require(parse_timestamp(run["created_at"]) <= parse_timestamp(record["finishedAt"]) <=
            parse_timestamp(run["updated_at"]) <= now + dt.timedelta(minutes=5), "record timestamp not bound to run")
    return {"runId": run_id, "runAttempt": attempt, "artifactId": artifact["id"],
            "artifactDigest": artifact["digest"], "supportingArtifacts": expected_support, "fullCourseIdentity":record["courseIdentity"], "sha": sha, "runner": runner_label, "verifiedAt": utc_now()}


def verify_from_environment():
    mode, event = context()
    require(mode == "candidate", "Mode C is required")
    run = int(event["inputs"]["verification_run_id"])
    result = verify_candidate(GithubAPI(os.environ.get("GH_TOKEN")), os.environ["GITHUB_SHA"], run, gate_contract(),
                              dispatch_visibility=repository_visibility(event["repository"]), runner_label=event["inputs"]["mac_runner"])
    summary(f"Trusted Mode B verified for exact SHA: run {result['runId']}, attempt {result['runAttempt']}.")
    return result


def verify_live_repository(api, event):
    """Recheck actual repository state before consuming either runner (and again on Mac)."""
    expected = repository_visibility(event.get("repository"))
    require(expected in ("public", "private") and repository_visibility(api.get("")) == expected,
            "repository visibility changed after dispatch; stop before building")
    return expected


def main():
    action = sys.argv[1]
    if action == "authorize":
        mode, event = context()
        verify_live_repository(GithubAPI(os.environ.get("GH_TOKEN")), event)
        gate_contract()
        summary(f"Authorized manual mode: {mode}; source {os.environ['GITHUB_SHA']}")
    elif action == "timed":
        context()
        timed(sys.argv[2], sys.argv[3:])
    elif action == "export-timing":
        mode, _ = context()
        require(mode == "full" and os.environ["GITHUB_JOB"] == "preflight", "not full preflight")
        rows = read_json(evidence() / "timing.json")
        check_timing(rows, ("basic", "engineering"))
        with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as f:
            f.write("timing=" + json.dumps(rows, separators=(",", ":")) + "\n")
    elif action == "record":
        make_record()
    elif action == "verify-candidate":
        verify_from_environment()
    else:
        raise VerificationError("unknown build operation")


if __name__ == "__main__":
    try:
        main()
    except (VerificationError, OSError, ValueError, KeyError, TypeError, AttributeError,
            zipfile.BadZipFile, subprocess.SubprocessError, urllib.error.URLError) as exc:
        # Do not print signed URLs, tokens, or raw server bodies.
        detail = str(exc) if isinstance(exc, VerificationError) else type(exc).__name__
        print(f"Build gate failed: {detail}. For missing/expired candidate evidence, run Mode B again.", file=sys.stderr)
        raise SystemExit(1)
