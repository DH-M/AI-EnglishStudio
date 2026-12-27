#!/usr/bin/env python3
"""Extract only the named R2 and formal P4.2 simulator screenshots."""
import json, os, re, struct, subprocess, tempfile
from pathlib import Path

NAMES = {
    "Listen", "PlaceA", "PlaceA1", "Help", "WordCard", "CloseListening", "Summary",
    "FormalListen", "FormalPlace", "FormalHelp", "FormalSummary", "FormalLarge",
}
# Preserve all 12 historical artifact filenames; the H-series adds distinct production
# views at named points in the real UI tests. Four-card design preview is not evidence
# that either speaking route is live, and must not satisfy a production screenshot.
NAMES = {"P42-" + name for name in NAMES} | {
    "P42H-Home-Fresh", "P42H-Home-Resume", "P42H-Home-Large", "P42H-Listening-Menu",
    "P42H-Word", "P42H-ExploreCard", "P42H-SummaryHome",
    "CourseAI-BuildIdentityLarge", "CourseAI-OfflineGuidance",
    "Course12-JadeOrb", "Course12-Compact", "Course12-Expanded",
    "P42H-DeskCard-Translations", "P42H-EmbeddedCard-Large", "P42H-Recap-Translation",
}
LABEL = re.compile(r"(" + "|".join(sorted(NAMES, key=lambda n: (-len(n), n))) + r")(?:[^A-Za-z0-9]|$)")
PNG = bytes.fromhex("89504e470d0a1a0a")

def entries(node):
    if isinstance(node, list):
        for item in node:
            yield from entries(item)
    if isinstance(node, dict):
        if "exportedFileName" in node:
            yield node
        for item in node.values():
            if isinstance(item, (list, dict)):
                yield from entries(item)

def main():
    out = Path(os.environ["RUNNER_TEMP"]) / "p0-evidence"
    model = (out / "simulator-model.txt").read_text().strip()
    if model not in {"iPhone 12", "iPhone 16"}:
        raise SystemExit("Unexpected simulator model for visual evidence.")
    with tempfile.TemporaryDirectory(prefix="p42-xct-attachments-", dir=out.parent) as tmp:
        temporary = Path(tmp)
        subprocess.run(["xcrun","xcresulttool","export","attachments","--path",str(out / "AppTests.xcresult"),
                        "--output-path",str(temporary)], check=True)
        manifest = json.loads((temporary / "manifest.json").read_bytes())
        validated = {}
        for attachment in entries(manifest):
            label = str(attachment.get("suggestedHumanReadableName", ""))
            match = LABEL.match(label)
            if match is None:
                continue
            name = match[1]
            filename = attachment["exportedFileName"]
            if not isinstance(filename, str) or Path(filename).name != filename or name in validated:
                raise ValueError("Ambiguous or invalid P42 screenshot attachment.")
            file = temporary / filename
            if file.is_symlink() or not file.is_file() or file.stat().st_size > 12_000_000:
                raise ValueError("Unexpected P42 screenshot file.")
            data = file.read_bytes()
            if len(data) < 24 or data[:8] != PNG or data[12:16] != b"IHDR":
                raise ValueError("Invalid P42 PNG screenshot.")
            w,h = struct.unpack(">II", data[16:24])
            if not (300 <= w <= 2000 and h > w and h <= 4000):
                raise ValueError("Unexpected P42 screenshot dimensions.")
            validated[name] = (data,w,h)
        if set(validated) != NAMES:
            raise RuntimeError("Missing P42 screenshot names: " + ", ".join(sorted(NAMES - set(validated))))
        screenshot_dir = out / "p42-screenshots"
        screenshot_dir.mkdir()
        dimensions = {}
        for name, (data,w,h) in sorted(validated.items()):
            filename = f"{name}.png"
            (screenshot_dir / filename).write_bytes(data)
            dimensions[filename] = [w,h]
        (screenshot_dir / "metadata.json").write_text(json.dumps({
            "deviceType": model, "system": "iOS 18.5 Simulator",
            "source": os.environ["GITHUB_SHA"], "pixels": dimensions, "isPhysicalDevice": False
        }, indent=2) + "\n")
        print("Verified R2 and formal native UI screenshots:", model, dimensions)

if __name__ == "__main__":
    main()
