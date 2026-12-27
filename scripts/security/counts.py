"""Count results without publishing source, package names, or report contents."""
import json
from pathlib import Path
import sys


def codeql(directory):
    files = list(Path(directory).rglob("*.sarif"))
    runs = [run for path in files for run in json.loads(path.read_text())["runs"]]
    if not runs or any(run["tool"]["driver"]["name"] != "CodeQL" for run in runs):
        raise ValueError("No CodeQL run found")
    for run in runs:
        if any(not i["executionSuccessful"] for i in run.get("invocations", [])):
            raise ValueError("CodeQL execution failed")
    count = sum(len(run["results"]) for run in runs)
    print(f"CodeQL: {count} results")
    print(f"review={count}")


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
    print(f"review={len(advisories)}")


if __name__ == "__main__":
    if sys.argv[1] == "codeql":
        codeql(sys.argv[2])
    elif sys.argv[1] == "osv":
        osv(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit("Unknown report type")
