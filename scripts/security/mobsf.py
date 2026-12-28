"""Run inside the disposable, network-disabled MobSF container."""
from collections import Counter
import os
import time

import requests


def scan():
    client = requests.Session()
    client.trust_env = False
    client.headers["Authorization"] = os.environ["MOBSF_API_KEY"]
    base = "http://127.0.0.1:8000/api/v1/"
    for _ in range(90):
        try:
            if client.get(base + "scans", timeout=4).ok:
                break
        except (requests.ConnectionError, requests.Timeout):
            pass
        time.sleep(2)
    else:
        raise SystemExit("MobSF did not become ready with authenticated API access.")

    def post(path, **args):
        response = client.post(base + path, timeout=600, **args)
        if response.status_code != 200:
            raise SystemExit(f"MobSF {path} returned HTTP {response.status_code}.")
        result = response.json()
        if not isinstance(result, dict) or "error" in result:
            raise SystemExit(f"MobSF {path} did not produce a result.")
        return result

    with open("/tmp/CareLoop.zip", "rb") as archive:
        upload = post("upload", files={"file": ("CareLoop.zip", archive, "application/zip")})
    request = {"hash": upload["hash"]}
    report = post("scan", data=request)
    if report.get("md5") != request["hash"] or "Swift" not in report.get("app_type", ""):
        raise SystemExit("MobSF could not confirm Swift analysis of this archive.")
    if not isinstance(report.get("code_analysis", {}).get("findings"), dict):
        raise SystemExit("Missing MobSF code analysis.")
    card = post("scorecard", data=request)
    if card.get("hash") != request["hash"]:
        raise SystemExit("MobSF scorecard did not match the archive.")
    totals = {}
    for key in ("high", "warning", "info", "hotspot"):
        if not isinstance(card.get(key), list):
            raise SystemExit("Incomplete MobSF scorecard.")
        totals[key] = len(card[key])
        # Restrict labels to a fixed vocabulary. Never echo descriptions, file paths or strings.
        categories = {"code": "source", "permissions": "configuration", "network": "transport",
                      "files": "storage", "trackers": "privacy", "secrets": "data handling"}
        counts = Counter(categories.get(item.get("section"), "other") for item in card[key])
        if counts:
            print(f"MobSF {key}: " + ", ".join(f"{v} {k}" for k, v in sorted(counts.items())))
    if os.environ.get("SAVE_LOCAL_SCORECARD") == "1":
        import json
        with open("/tmp/scorecard.json", "x") as stream:
            json.dump(card, stream, indent=2)
    print("MobSF Swift source: " + ", ".join(f"{v} {k}" for k, v in totals.items()))
    print("review=" + str(sum(totals[k] for k in ("high", "warning", "hotspot"))))


if __name__ == "__main__":
    scan()
