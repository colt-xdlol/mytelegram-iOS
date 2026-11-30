#!/usr/bin/env python3
"""Preserve capabilities for AltStore without compiling or signing for a device."""
import argparse
from pathlib import Path
import plistlib
import subprocess
import tempfile
import zipfile


def prepare(source, destination):
    with zipfile.ZipFile(source) as archive, tempfile.TemporaryDirectory() as temporary:
        main_plists = [name for name in archive.namelist()
                       if name.startswith("Payload/") and name.count("/") == 2 and name.endswith(".app/Info.plist")]
        if len(main_plists) != 1:
            raise ValueError("Expected one main application")
        main_plist = main_plists[0]
        app_prefix = main_plist[:-len("Info.plist")]
        base_id = plistlib.loads(archive.read(main_plist))["CFBundleIdentifier"]
        team = "C67CF9S4VU"
        group = "group." + base_id
        bundle_plists = [main_plist] + [name for name in archive.namelist()
            if name.startswith(app_prefix) and name.endswith(".appex/Info.plist")]
        replacements = {}
        root = Path(temporary)
        for index, name in enumerate(bundle_plists):
            info = plistlib.loads(archive.read(name))
            executable = name[:-len("Info.plist")] + info["CFBundleExecutable"]
            binary = root / ("binary-%d" % index)
            binary.write_bytes(archive.read(executable))
            entitlements = root / ("capabilities-%d.plist" % index)
            entitlements.write_bytes(plistlib.dumps({
                "application-identifier": team + "." + info["CFBundleIdentifier"],
                "com.apple.developer.team-identifier": team,
                "com.apple.security.application-groups": [group],
                "keychain-access-groups": [team + "." + base_id],
            }))
            subprocess.run(["ldid", "-S" + str(entitlements), str(binary)], check=True)
            result = subprocess.run(["ldid", "-e", str(binary)], check=True, capture_output=True)
            actual = plistlib.loads(result.stdout)
            if actual.get("com.apple.security.application-groups") != [group]:
                raise ValueError("Missing App Group in " + executable)
            replacements[executable] = binary.read_bytes()
            print("Verified capabilities:", info["CFBundleIdentifier"])

        destination.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(destination, "w") as output:
            for entry in archive.infolist():
                output.writestr(entry, replacements.get(entry.filename, archive.read(entry)))
        with zipfile.ZipFile(destination) as check:
            if check.testzip() is not None:
                raise ValueError("Invalid IPA archive")
        print("Prepared AltStore metadata for", len(bundle_plists), "bundles")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    arguments = parser.parse_args()
    prepare(arguments.source, arguments.destination)
