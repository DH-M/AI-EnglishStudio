"""Check the revision and upstream of every remote checkout actually consumed by this build."""
import argparse
import json
from pathlib import Path
import subprocess
import urllib.parse

from p1_dependency_pins import APPROVALS, approved, load


def git(folder, *args):
    return subprocess.check_output(["git", "-C", str(folder), *args], text=True).strip()


def verify_checkout(checkout, roots, identity, source, revision):
    if git(checkout, "rev-parse", "--verify", "HEAD^{commit}") != revision:
        raise SystemExit("unexpected HEAD in real checkout for " + identity)
    here = checkout
    for _ in range(5):
        url = git(here, "config", "--local", "--get", "remote.origin.url")
        if url.lower().removesuffix(".git") == source:
            return {"identity": identity, "revision": revision, "officialOrigin": True}
        u = urllib.parse.urlsplit(url)
        if u.scheme not in ("", "file") or u.netloc not in ("", "localhost"):
            break
        # SwiftPM may use a local bare mirror of the exact official repo.
        candidate = Path(urllib.parse.unquote(u.path))
        candidate = (here / candidate).resolve()
        if not candidate.is_dir() or not any(candidate.is_relative_to(r.resolve()) for r in roots):
            break
        here = candidate
    raise SystemExit("unable to verify checkout origin for " + identity)


def verify(path, roots):
    wanted = approved(load(APPROVALS))
    present = [p for p in path.iterdir() if p.is_dir()]
    by_id = {p.name.casefold(): p for p in present}
    if set(by_id) != set(wanted) or len(present) != len(by_id):
        raise SystemExit("actual checkout set does not match approved dependencies")
    return [verify_checkout(by_id[key], roots, key, source, rev)
            for key, (_, source, version, rev) in sorted(wanted.items())]


if __name__ == "__main__":
    import os
    a = argparse.ArgumentParser()
    a.add_argument("checkouts", type=Path)
    a.add_argument("evidence", type=Path)
    args = a.parse_args()
    result = verify(args.checkouts, [Path(os.environ["RUNNER_TEMP"]), Path("packages/LocalDataSpike/.build"),
                                    Path.home() / "Library/Caches/org.swift.swiftpm", Path.home() / ".cache/org.swift.swiftpm"])
    args.evidence.write_text(json.dumps(result) + "\n", encoding="utf-8")
    print("Verified checkout revision and upstream for", len(result), "approved dependencies.")
