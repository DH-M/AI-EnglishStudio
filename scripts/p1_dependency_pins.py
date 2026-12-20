#!/usr/bin/env python3
"""Compare SwiftPM/Xcode locks to reviewed dependency records. No network or resolution."""
import argparse
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
APPROVALS = ROOT / "config/p1-approved-pins.json"

def unique(obj):
    result = {}
    for key, value in obj:
        if key in result:
            raise ValueError("duplicate JSON key")
        result[key] = value
    return result

def load(path):
    return json.loads(Path(path).read_bytes(), object_pairs_hook=unique)

def record(identity, kind, location, version, revision):
    if (not isinstance(identity, str) or not re.fullmatch(r"[a-z0-9][a-z0-9._-]*", identity) or
        kind != "remoteSourceControl" or not isinstance(location, str) or
        not re.fullmatch(r"https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", location) or
        any(part in (".", "..") for part in location.split("/")) or
        not isinstance(revision, str) or not re.fullmatch(r"[a-f0-9]{40}", revision) or
        not isinstance(version, str) or not re.fullmatch(r"\d+\.\d+\.\d+(?:-[\w.-]+)?", version)):
        raise ValueError("invalid dependency record")
    # Both forms are GitHub's same canonical remote; no untrusted schemes, ports, suffixes or userinfo.
    return identity, (kind, location.removesuffix(".git").lower(), version, revision)

def keyed(items):
    out = {}
    for identity, state in items:
        if identity in out:
            raise ValueError("duplicate dependency identity")
        out[identity] = state
    return out

def approved(doc):
    if set(doc) != {"approved","schema"} or type(doc["schema"]) is not int or doc["schema"] != 1 or type(doc["approved"]) is not list:
        raise ValueError("invalid dependency approvals")
    required = {"identity","kind","location","version","revision"}
    if not all(type(row) is dict and set(row) == required for row in doc["approved"]):
        raise ValueError("invalid record in dependency approvals")
    return keyed(record(**row) for row in doc["approved"])

def check(lock, expected):
    if type(lock.get("version")) is not int or lock["version"] not in {2,3} or type(lock.get("pins")) is not list:
        raise ValueError("unsupported or missing SwiftPM lock format")
    entries = []
    for row in lock["pins"]:
        if type(row) is not dict or set(row) != {"identity","kind","location","state"}:
            raise ValueError("invalid SwiftPM pin")
        state = row["state"]
        if type(state) is not dict or set(state) != {"version","revision"}:
            raise ValueError("version and revision are both required")
        entries.append(record(row["identity"], row["kind"], row["location"], state["version"], state["revision"]))
    if keyed(entries) != expected:
        raise ValueError("lock differs from approved dependency inventory")
    return len(entries)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("lock", nargs="+", type=Path)
    args = parser.parse_args()
    inventory = approved(load(APPROVALS))
    for item in args.lock:
        check(load(item), inventory)
    print(f"Verified {len(args.lock)} lock(s) against {len(inventory)} approved dependency pin(s).")

if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        sys.exit("Failed dependency validation: malformed inventory/lock, source mismatch, or missing/unapproved pins.")
