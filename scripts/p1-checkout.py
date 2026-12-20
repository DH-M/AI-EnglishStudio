"""Check the revision and upstream of the GRDB clone actually consumed by this build."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import urllib.parse

EXPECTED = "8ba1bc9a96afc731a000fd4136dd13a5a46297bd"
OFFICIAL = "https://github.com/groue/grdb.swift"


def git(folder, *args):
    return subprocess.check_output(["git", "-C", str(folder), *args], text=True).strip()


def verify(path, roots):
    checkouts = [p for p in path.iterdir() if p.is_dir() and p.name.casefold() == "grdb.swift"]
    if len(checkouts) != 1:
        raise SystemExit("expected one actual GRDB checkout at " + str(path.name))
    checkout = checkouts[0]
    if git(checkout, "rev-parse", "--verify", "HEAD^{commit}") != EXPECTED:
        raise SystemExit("unexpected GRDB HEAD in real build checkout")
    here = checkout
    for _ in range(5):
        url = git(here, "config", "--local", "--get", "remote.origin.url")
        if url.lower().removesuffix(".git") == OFFICIAL:
            return {"identity": "grdb.swift", "revision": EXPECTED, "officialOrigin": True}
        u = urllib.parse.urlsplit(url)
        if u.scheme not in ("", "file") or u.netloc not in ("", "localhost"):
            break
        # SwiftPM may use a local bare mirror of the exact official repo.
        candidate = Path(urllib.parse.unquote(u.path))
        candidate = (here / candidate).resolve()
        if not candidate.is_dir() or not any(candidate.is_relative_to(r.resolve()) for r in roots):
            break
        here = candidate
    raise SystemExit("unable to verify actual GRDB checkout origin back to approved HTTPS source")


if __name__ == "__main__":
    import os
    a = argparse.ArgumentParser()
    a.add_argument("checkouts", type=Path)
    a.add_argument("evidence", type=Path)
    args = a.parse_args()
    result = verify(args.checkouts, [Path(os.environ["RUNNER_TEMP"]), Path("packages/LocalDataSpike/.build"),
                                    Path.home() / "Library/Caches/org.swift.swiftpm", Path.home() / ".cache/org.swift.swiftpm"])
    args.evidence.write_text(json.dumps(result) + "\n", encoding="utf-8")
    print("Verified real GRDB checkout revision and origin:", result["revision"])
