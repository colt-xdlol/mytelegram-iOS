#!/usr/bin/env python3
"""Install Metal when absent, then verify the tools needed by the full CI build."""
import json
import re
from pathlib import Path
import subprocess
import tempfile


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def main():
    # Bazel removes the shell environment, so test the same xcrun entry point.
    metal_env = {"PATH": "/bin:/usr/bin:/usr/local/bin", "APPLE_SDK_PLATFORM": "iPhoneOS"}
    version = subprocess.run(["/usr/bin/xcrun", "--sdk", "iphoneos", "metal", "--version"], env=metal_env, capture_output=True, text=True)
    if version.returncode:
        print("Installing the missing Metal Toolchain before building", flush=True)
        run("/usr/bin/xcodebuild", "-downloadComponent", "metalToolchain")
    with tempfile.TemporaryDirectory(prefix="astragram-metal-") as temporary:
        source = Path(temporary) / "probe.metal"
        source.write_text("#include <metal_stdlib>\nusing namespace metal;\nkernel void probe(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i; }\n")
        output = Path(temporary) / "probe.air"
        run("/usr/bin/xcrun", "--sdk", "iphoneos", "metal", "-c", "-target", "air64-apple-ios15.0", str(source), "-o", str(output), env=metal_env)
        if not output.is_file() or output.stat().st_size == 0:
            raise RuntimeError("Metal did not produce its compiled output")
    runtimes = json.loads(subprocess.check_output(["/usr/bin/xcrun", "simctl", "list", "runtimes", "--json"], text=True))["runtimes"]
    if not any(item.get("isAvailable") and item.get("version") == "27.1" and ".iOS-" in item.get("identifier", "") for item in runtimes):
        available = [item.get("version") for item in runtimes if item.get("isAvailable")]
        raise RuntimeError("iOS 27.1 test simulator is missing; available runtimes: " + str(available))
    runtime = next(item for item in runtimes if item.get("isAvailable") and item.get("version") == "27.1" and ".iOS-" in item.get("identifier", ""))
    inventory = json.loads(subprocess.check_output(["/usr/bin/xcrun", "simctl", "list", "devicetypes", "--json"], text=True))["devicetypes"]
    supported = {item["identifier"] if isinstance(item, dict) else item for item in runtime.get("supportedDeviceTypes", [])}
    candidates = [item for item in inventory if item["name"].startswith("iPhone") and (not supported or item["identifier"] in supported)]
    device = None
    selected = None
    for candidate in reversed(candidates):
        attempt = subprocess.run([
            "/usr/bin/xcrun", "simctl", "create", "AstraGram-CI-preflight",
            candidate["identifier"], runtime["identifier"]
        ], capture_output=True, text=True)
        if attempt.returncode == 0:
            device = attempt.stdout.strip()
            selected = candidate
            break
        print("Simulator model unavailable: " + candidate["name"] + ": " + attempt.stderr.strip(), flush=True)
    if device is None:
        raise RuntimeError("No compatible iPhone simulator could be created for " + runtime["identifier"])
    try:
        run("/usr/bin/xcrun", "simctl", "boot", device)
        run("/usr/bin/xcrun", "simctl", "bootstatus", device, "-b", timeout=180)
    finally:
        subprocess.run(["/usr/bin/xcrun", "simctl", "shutdown", device], check=False)
        run("/usr/bin/xcrun", "simctl", "delete", device)
    # The test runner must use the exact model that passed the boot check.
    build = Path("submodules/TelegramApi/BUILD")
    source = build.read_text()
    pattern = r'(name = "TelegramApiTestRunner",\s*device_type = ")[^"]+("[,]\s*os_version = ")[^"]+("[,]?)'
    source, replacements = re.subn(pattern, lambda match: match[1] + selected["name"] + match[2] + runtime["version"] + match[3], source)
    if replacements != 1:
        raise RuntimeError("TelegramApiTestRunner definition was not found")
    build.write_text(source)
    print("Metal compilation and simulator boot checks passed: " + selected["name"] + " / iOS " + runtime["version"], flush=True)



if __name__ == "__main__":
    main()
