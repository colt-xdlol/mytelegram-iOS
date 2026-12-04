#!/usr/bin/env python3
"""Install Metal when absent, then verify the tools needed by the full CI build."""
import json
from pathlib import Path
import subprocess
import tempfile


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def select_test_simulator(runtime_id, device_groups, device_types):
    type_names = {item["identifier"]: item["name"] for item in device_types}
    candidates = []
    for device in device_groups.get(runtime_id, []):
        if not device.get("isAvailable"):
            continue
        name = type_names.get(device.get("deviceTypeIdentifier"))
        if name is None and device.get("name") in type_names.values():
            name = device["name"]
        if name and name.startswith("iPhone"):
            candidates.append((device.get("state") != "Booted", name, device["udid"]))
    if not candidates:
        raise RuntimeError("No available iPhone belongs to the selected simulator runtime: " + runtime_id)
    _, name, udid = sorted(candidates)[0]
    return name, udid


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
    runtime_id = next(item["identifier"] for item in runtimes if item.get("isAvailable") and item.get("version") == "27.1" and ".iOS-" in item.get("identifier", ""))
    devices = json.loads(subprocess.check_output(["/usr/bin/xcrun", "simctl", "list", "devices", "--json"], text=True))["devices"]
    types = json.loads(subprocess.check_output(["/usr/bin/xcrun", "simctl", "list", "devicetypes", "--json"], text=True))["devicetypes"]
    device_name, udid = select_test_simulator(runtime_id, devices, types)
    run("/usr/bin/xcrun", "simctl", "bootstatus", udid, "-b")
    root = Path(__file__).resolve().parents[2]
    with (root / ".bazelrc").open("a") as stream:
        stream.write('\ntest --@build_bazel_rules_apple//apple:ios_simulator_device=' + json.dumps(device_name) + '\n')
    print("Metal compilation and simulator boot passed: " + device_name + " / iOS 27.1", flush=True)


if __name__ == "__main__":
    main()
