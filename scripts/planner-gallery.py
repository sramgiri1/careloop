"""Export only the explicitly named, fictional planner fixtures."""
import json
import os
import pathlib
import re
import subprocess
import sys

source, output = map(pathlib.Path, sys.argv[1:3])
output.mkdir(parents=True, exist_ok=True)
for test in json.loads((source / "manifest.json").read_text()):
    for item in test["attachments"]:
        name = item.get("suggestedHumanReadableName", "")
        match = re.fullmatch(r"Planner-([a-z-]+)(?:[._ ].*)?", name)
        if not match:
            continue
        image = source / pathlib.Path(item["exportedFileName"]).name
        target = output / (match[1] + ".png")
        subprocess.run(["sips", "-s", "format", "png", str(image), "--out", str(target)], check=True)
metadata = [os.environ.get("GITHUB_SHA", "local"), *sys.argv[3:]]
(output / "device.txt").write_text("\n".join(metadata) + "\n")
expected = {"home", "all", "agenda"}
if len(sys.argv) == 5:
    expected.update("organizer caregiver receiver list week next-week selected-day private review saved offer accepted".split())
if expected.difference(p.stem for p in output.glob("*.png")):
    sys.exit("Incomplete planner screenshot gallery")
