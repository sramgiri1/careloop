"""Configuration checks only. Neither these checks nor coverage imply MASVS compliance."""
from pathlib import Path
import plistlib
import re
from urllib.parse import urlsplit

GROUPS = {"STORAGE": 2, "CRYPTO": 2, "AUTH": 3, "NETWORK": 2,
          "PLATFORM": 3, "CODE": 4, "RESILIENCE": 4, "PRIVACY": 4}


def read_plist(path):
    with Path(path).open("rb") as stream:
        return plistlib.load(stream)


def review():
    register = Path("docs/CARELOOP_SECURITY.md").read_text()
    controls = re.findall(r"^\| (MASVS-[A-Z]+-\d+) \| [^|]+ \| (Open|Verified|Excluded) \|$",
                          register, flags=re.M)
    expected = {f"MASVS-{name}-{i}" for name, n in GROUPS.items() for i in range(1, n + 1)}
    if len(controls) != len(expected) or {c for c, _ in controls} != expected:
        raise ValueError("Missing, duplicate or malformed MASVS register entry")
    pending = sum(status == "Open" for _, status in controls)
    print(f"MASVS register: {len(controls)} controls, {pending} open")
    print(f"pending={pending}")
    release = read_plist("ios/CareLoop/Resources/Info.plist")
    debug = read_plist("ios/CareLoop/Resources/Debug-Info.plist")
    if debug.pop("NSAppTransportSecurity", None) != {
        "NSExceptionDomains": {"127.0.0.1": {"NSExceptionAllowsInsecureHTTPLoads": True}}
    } or debug != release:
        raise ValueError("Debug plist must match Release except for simulator loopback")
    for path in ["ios/CareLoop/Resources/Info.plist", "ios/PlannerWidgets/Info.plist"]:
        ats = read_plist(path).get("NSAppTransportSecurity", {})
        if ats:
            raise ValueError("Release transport exception requires review")
    for target in ("CareLoop", "PlannerWidgets"):
        config = read_plist(f"ios/{target}/{target}.entitlements")
        if config.get("com.apple.security.application-groups") != ["group.com.careloop.ios"]:
            raise ValueError("Review app group boundary")
        if config.get("get-task-allow"):
            raise ValueError("Debugger entitlement in committed settings")
    project = Path("ios/CareLoop.xcodeproj/project.pbxproj").read_text()
    for block in project.split("isa = XCBuildConfiguration;")[1:]:
        settings = block.split("};", 1)[0]
        if "CARELOOP_API_BASE_URL =" in settings:
            plist = "Debug-Info.plist" if 'CARELOOP_API_BASE_URL = "http://127.0.0.1:3000";' in settings else "Info.plist"
            if f"INFOPLIST_FILE = CareLoop/Resources/{plist};" not in settings:
                raise ValueError("API setting and app plist mismatch")
    origins = re.findall(r'CARELOOP_API_BASE_URL = "([^"]+)";', project)
    releases = [urlsplit(u) for u in origins if u != "http://127.0.0.1:3000"]
    ready = bool(releases) and all(u.scheme == "https" and u.hostname and
                                   not u.hostname.endswith(".example") and
                                   u.hostname not in {"localhost", "127.0.0.1", "::1"}
                                   for u in releases)
    print("Release API setting: " + ("review deployment separately" if ready else "HOLD"))
    print("endpoint=" + ("review" if ready else "hold"))


if __name__ == "__main__":
    review()
