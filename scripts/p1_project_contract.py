"""Semantic generation contract; do not require equal PBX UUIDs across runs."""
import collections
import json
import pathlib
import subprocess
import xml.etree.ElementTree as ET

IOS = pathlib.Path("ios")
NAME = "EnglishStudioSpike"
PROJECT = IOS / (NAME + ".xcodeproj")
raw = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(PROJECT / "project.pbxproj")])
db = json.loads(raw)
obj = db["objects"]
root = obj[db["rootObject"]]


def configs(owner):
    return {obj[c]["name"]: obj[c].get("buildSettings", {}) for c in
            obj[owner["buildConfigurationList"]]["buildConfigurations"]}


def require(check, message):
    if not check:
        raise SystemExit(message)


scheme = ET.parse(PROJECT / "xcshareddata/xcschemes" / (NAME + ".xcscheme"))
tests = sorted(t.find("BuildableReference").attrib["BlueprintName"] for t in
               scheme.findall("./TestAction/Testables/TestableReference") if t.get("skipped") != "YES")
required_targets = {NAME, NAME + "Tests"}
require(set(obj[i]["name"] for i in root["targets"]) == required_targets, "target drift")
require(tests == [NAME + "Tests"], "missing/disabled hosted tests")
report = {"scheme": NAME, "testables": tests, "targets": {}}
pc = configs(root)
for tid in root["targets"]:
    target = obj[tid]
    name = target["name"]
    tc = configs(target)
    require(set(tc) == set(pc) == {"Debug", "Release"}, "configuration drift")
    phases = collections.defaultdict(list)
    for pid in target["buildPhases"]:
        phase = obj[pid]
        for bid in phase.get("files", []):
            bf = obj[bid]
            item = obj[bf.get("fileRef") or bf["productRef"]]
            phases[phase["isa"]].append(item.get("path") or item.get("productName") or item["name"])
    sources = sorted(pathlib.PurePosixPath(p).name for p in phases["PBXSourcesBuildPhase"])
    expected = sorted(p.name for p in (IOS / ("SpikeApp" if name == NAME else "SpikeTests")).rglob("*.swift"))
    require(sources == expected, "source membership mismatch: " + name)
    product = obj[target["productReference"]]["path"]
    require(product == (NAME + ".app" if name == NAME else NAME + "Tests.xctest"), "product name drift")
    required = {
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "TARGETED_DEVICE_FAMILY": "1",
        "PRODUCT_BUNDLE_IDENTIFIER": "com.dhm.aienglishstudio.spike" + ("" if name == NAME else ".tests"),
        "SWIFT_VERSION": "5.0", "GENERATE_INFOPLIST_FILE": "YES",
    }
    if name != NAME:
        required["TEST_HOST"] = "$(BUILT_PRODUCTS_DIR)/EnglishStudioSpike.app/EnglishStudioSpike"
        required["BUNDLE_LOADER"] = "$(TEST_HOST)"
    checked = {}
    for config, specific in tc.items():
        vals = {**pc[config], **specific}
        for key, value in required.items():
            require(str(vals.get(key)) == value, f"{name} {config} {key}: {vals.get(key)}")
        if name == NAME:
            require(all(vals.get("INFOPLIST_KEY_" + s) for s in
                    ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"]), "permission purpose missing")
        checked[config] = {k: vals[k] for k in sorted(required)}
    report["targets"][name] = {"sources": sources, "product": product, "settings": checked,
                               "resources": sorted(phases["PBXResourcesBuildPhase"])}
print(json.dumps(report, sort_keys=True, indent=2))
