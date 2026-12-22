"""Export only the explicitly named, fictional planner fixtures."""
import json
import os
import pathlib
import re
import subprocess
import sys

source, output = map(pathlib.Path, sys.argv[1:3])
output.mkdir(exist_ok=True)
for test in json.loads((source / "manifest.json").read_text()):
    for item in test["attachments"]:
        name = item.get("suggestedHumanReadableName", "")
        match = re.fullmatch(r"Planner-([a-z-]+)(?:[._ ].*)?", name)
        if not match:
            continue
        image = source / pathlib.Path(item["exportedFileName"]).name
        target = output / (match[1] + ".png")
        subprocess.run(["sips", "-s", "format", "png", str(image), "--out", str(target)], check=True)
metadata = [os.environ["GITHUB_SHA"], *sys.argv[3:], "Simulator defaults"]
(output / "device.txt").write_text("\n".join(metadata) + "\n")
if len(list(output.glob("*.png"))) < 11:
    sys.exit("Incomplete planner screenshot gallery")
