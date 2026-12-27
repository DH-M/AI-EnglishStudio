"""Normalize generated app/test memberships and effective target settings instead of PBX UUIDs."""
import collections
import json
import pathlib
import os
import re
import subprocess
import xml.etree.ElementTree as ET
from p1_ci_context import CONFIG

IOS = pathlib.Path("ios")
NAME = CONFIG["scheme"]
PROJECT = pathlib.Path(CONFIG["project"])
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


def artifact_path(gid, prefix, table):
    group = obj[gid]
    for child_id in group.get("children", []):
        child = obj[child_id]
        if child.get("sourceTree") not in ("<group>", "SOURCE_ROOT"):
            continue  # framework SDKs and built products are not source members
        base = pathlib.PurePosixPath(".") if child.get("sourceTree") == "SOURCE_ROOT" else prefix
        path = base / child.get("path", "")
        if child["isa"] in ("PBXGroup", "PBXVariantGroup"):
            artifact_path(child_id, path, table)
        else:
            table[child_id] = os.path.normpath(path.as_posix()).replace(os.sep, "/")


def clean_value(value):
    return " ".join(value) if isinstance(value, list) else str(value)


paths = {}
artifact_path(root["mainGroup"], pathlib.PurePosixPath("."), paths)
scheme = ET.parse(PROJECT / "xcshareddata/xcschemes" / (NAME + ".xcscheme"))
testables = sorted(t.find("BuildableReference").attrib["BlueprintName"] for t in
                   scheme.findall("./TestAction/Testables/TestableReference") if t.get("skipped") != "YES")
roots = CONFIG["swiftRoots"]
require(set(obj[i]["name"] for i in root["targets"]) == set(roots), "target drift")
require(set(testables) == set(roots) - {NAME}, "missing or disabled test target")
for tag, config in (("TestAction","Debug"),("LaunchAction","Debug"),("ProfileAction","Release"),
                    ("AnalyzeAction","Debug"),("ArchiveAction","Release")):
    require(scheme.find(tag).get("buildConfiguration") == config, f"scheme {tag} config drift")
pkg = [obj[k] for k in root.get("packageReferences", [])]
require(all(p["isa"] == "XCLocalSwiftPackageReference" for p in pkg) and sorted(p["relativePath"].rstrip("/") for p in pkg) == ["../packages/CourseAssistantKit", "../packages/LocalDataSpike"], "local project package reference drift")
report = {"scheme": NAME, "testables": testables, "targets": {}}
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
            key = bf.get("fileRef") or bf["productRef"]
            item = obj[key]
            phases[phase["isa"]].append(paths.get(key) or item.get("productName") or item.get("path") or item.get("name"))
    sources = sorted(phases["PBXSourcesBuildPhase"])
    expected = sorted(p.relative_to(IOS).as_posix() for source in roots[name] for p in (IOS/source).rglob("*.swift"))
    require(sources == expected and len(set(s.casefold() for s in sources)) == len(sources),
            f"source paths mismatch for {name}: {sources} vs {expected}")
    if name == NAME:
        entries=[f for f in sources if re.search(r"(?m)^\s*@main\b",(IOS/f).read_text(encoding="utf-8"))]
        require(entries==["SpikeApp/EnglishStudioSpikeApp.swift"] and
                re.search(r"@main\s+(?:@MainActor\s+)?struct\s+EnglishStudioSpikeApp\s*:\s*App\b",(IOS/entries[0]).read_text(encoding="utf-8")),
                "production SwiftUI entry drift")
    resources = sorted(phases["PBXResourcesBuildPhase"])
    require(resources == sorted(CONFIG["resourceRoots"][name]), f"unexpected resources for {name}: {resources}")
    product = obj[target["productReference"]]["path"]
    app = name == NAME
    unit = name == NAME + "Tests"
    require(product == (NAME + ".app" if app else name + ".xctest"), "product name drift")
    if app:
        require(sorted(obj[k]["productName"] for k in target.get("packageProductDependencies", [])) == ["CourseAssistantKit", "LocalDataSpike", "StudioData", "StudioDomain"],
                "local package product drift")
    elif name == "CourseAssistantKitAcceptanceTests":
        require([obj[k]["productName"] for k in target.get("packageProductDependencies", [])] == ["CourseAssistantKit"], "assistant acceptance scope")
        require(not target.get("dependencies"), "assistant logic tests unexpectedly depend on an app")
    else:
        deps = {obj[obj[k]["target"]]["name"] for k in target.get("dependencies", []) if "target" in obj[k]}
        require(NAME in deps, "test host dependency missing")
    required = {
        "IPHONEOS_DEPLOYMENT_TARGET": CONFIG["minimumOS"], "TARGETED_DEVICE_FAMILY": "1",
        "PRODUCT_BUNDLE_IDENTIFIER": CONFIG["bundle"] + ("" if app else ".tests" if unit else ".assistanttests" if name == "CourseAssistantKitAcceptanceTests" else ".shelluitests"),
        "SWIFT_VERSION": "5.0", "GENERATE_INFOPLIST_FILE": "YES", "CODE_SIGN_STYLE": "Automatic",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator", "SDKROOT": "iphoneos",
    }
    if app:
        required.update({
            "INFOPLIST_FILE": "ResourcesSupport/CourseBuildInfo.plist",
            "MARKETING_VERSION": CONFIG["version"], "CURRENT_PROJECT_VERSION": CONFIG["build"],
            "INFOPLIST_KEY_CFBundleDisplayName": "AI English Studio",
            "INFOPLIST_KEY_NSMicrophoneUsageDescription": "你主动录音时保存到本机。开启前台 AI 连续语音时临时收音，不保存这段音频。",
            "INFOPLIST_KEY_NSSpeechRecognitionUsageDescription": "用设备端识别本机练习录音或你开启的前台 AI 语音。经你同意，仅将识别文字与允许的引用发送给所选模型。",
            "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks", "SUPPORTS_MACCATALYST":"NO",
        })
    if name in (NAME, "EnglishStudioShellUITests"):
        required["INFOPLIST_FILE"]="ResourcesSupport/CourseBuildInfo.plist"
        required["STUDIO_SOURCE_REVISION"]="LOCAL-UNVERIFIED"
    if unit:
        required["TEST_HOST"] = "$(BUILT_PRODUCTS_DIR)/" + NAME + ".app/" + NAME
        required["BUNDLE_LOADER"] = "$(TEST_HOST)"
        required["LD_RUNPATH_SEARCH_PATHS"] = "$(inherited) @executable_path/Frameworks @loader_path/Frameworks"
    checked = {}
    for config, specific in tc.items():
        vals = {**pc[config], **specific}
        values = {**required, **({"ENABLE_TESTABILITY": "YES", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"}
                                  if config == "Debug" else {"SWIFT_COMPILATION_MODE":"wholemodule"})}
        require(not vals.get("DEVELOPMENT_TEAM") and not vals.get("PROVISIONING_PROFILE_SPECIFIER"),
                "unexpected signing identity in configuration")
        for key, value in values.items():
            require(clean_value(vals.get(key)) == value, f"{name} {config} {key}: {vals.get(key)}")
        checked[config] = {k: clean_value(vals[k]) for k in sorted(values)}
    report["targets"][name] = {"sources": sources, "product": product, "settings": checked, "resources": resources}
print(json.dumps(report, sort_keys=True, indent=2))
