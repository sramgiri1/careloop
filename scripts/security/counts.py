"""Count results without publishing source, package names, or report contents."""
from collections import Counter
import json
from urllib.parse import unquote, urlparse
from pathlib import Path
import sys


def scope(uri):
    path = unquote(urlparse(uri).path)
    if path.startswith("/"):
        try:
            path = Path(path).relative_to(Path.cwd()).as_posix()
        except ValueError:
            return "other"
    path = path.removeprefix("./")
    if path.startswith(("test/", "ios/CareLoopTests/", "ios/CareLoopUITests/")):
        return "tests"
    if path.startswith(("scripts/", ".github/")):
        return "tooling"
    if path.startswith(("src/", "ios/CareLoop/", "ios/PlannerWidgets/", "ios/Shared/")):
        return "product"
    return "other"


def codeql(directory):
    files = list(Path(directory).rglob("*.sarif"))
    runs = [run for path in files for run in json.loads(path.read_text())["runs"]]
    if not runs or any(run["tool"]["driver"]["name"] != "CodeQL" for run in runs):
        raise ValueError("No CodeQL run found")
    for run in runs:
        if any(not i["executionSuccessful"] for i in run.get("invocations", [])):
            raise ValueError("CodeQL execution failed")
    areas = Counter()
    # Fixed labels only. Never echo arbitrary rule IDs or report text.
    known = {"js/missing-rate-limiting": "rate limiting",
             "js/insufficient-password-hash": "password hashing"}
    groups = Counter()
    for run in runs:
        artifacts = run.get("artifacts", [])
        for hit in run["results"]:
            groups[known.get(hit.get("ruleId"), "other")] += 1
            locations = hit.get("locations") or [{}]
            source = locations[0].get("physicalLocation", {}).get("artifactLocation", {})
            if not source.get("uri") and 0 <= source.get("index", -1) < len(artifacts):
                source = artifacts[source["index"]].get("location", {})
            areas[scope(source.get("uri", ""))] += 1
    count = sum(areas.values())
    if groups["rate limiting"] or groups["password hashing"]:
        print("Baseline rule counts: " + ", ".join(
            f"{groups[k]} {k}" for k in ("rate limiting", "password hashing", "other")))
    print("Primary locations: " + ", ".join(
        f"{areas[k]} {k}" for k in ("product", "tests", "tooling", "other")))
    print(f"CodeQL: {count} results")
    print(f"review={count}")


def dependency_types(lock, matches):
    groups = Counter()
    direct = set(lock["packages"][""].get("dependencies", {}))
    records = {}
    for name, item in lock["packages"].items():
        if name and "version" in item:
            key = (item.get("name", name.split("node_modules/")[-1]), item["version"])
            kind = "development" if item.get("dev") else "transitive"
            if name == f"node_modules/{key[0]}" and key[0] in direct:
                kind = "direct"
            records.setdefault(key, set()).add(kind)
    for key in matches:
        kinds = records.get(key, set())
        groups[next((k for k in ("direct", "transitive", "development") if k in kinds), "other")] += 1
    return groups


def osv(path, outcome):
    results = json.loads(Path(path).read_text())["results"]
    if not isinstance(results, list):
        raise ValueError("Invalid OSV results")
    packages = set()
    advisories = set()
    for result in results:
        for record in result["packages"]:
            for item in record.get("vulnerabilities", []):
                packages.add((record["package"]["name"], record["package"]["version"]))
                advisories.add(item["id"])
    if outcome != ("failure" if advisories else "success"):
        raise ValueError("OSV exit status and report do not agree, review scanner execution")
    print(f"OSV npm lockfile: {len(advisories)} unique advisory IDs across {len(packages)} package versions")
    groups = dependency_types(json.loads(Path("package-lock.json").read_text()), packages)
    print("Matched package versions: " + ", ".join(
        f"{groups[k]} {k}" for k in ("direct", "transitive", "development", "other")))
    print(f"review={len(advisories)}")


if __name__ == "__main__":
    if sys.argv[1] == "codeql":
        codeql(sys.argv[2])
    elif sys.argv[1] == "osv":
        osv(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit("Unknown report type")
