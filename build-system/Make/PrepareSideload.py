#!/usr/bin/env python3
"""Attach capability metadata to an unsigned IPA for a sideloading re-signer."""
import argparse
from pathlib import Path
import plistlib
import subprocess
import tempfile


def run(*arguments):
    subprocess.run(arguments, check=True)


def prepare(source, destination):
    with tempfile.TemporaryDirectory(prefix="astragram-sideload-") as temporary:
        root = Path(temporary)
        run("ditto", "-x", "-k", str(source.resolve()), str(root))
        apps = list((root / "Payload").glob("*.app"))
        if len(apps) != 1:
            raise ValueError("Expected one main app in Payload")
        app = apps[0]
        info = plistlib.loads((app / "Info.plist").read_bytes())
        base_id = info["CFBundleIdentifier"]
        group = "group." + base_id
        # Placeholder identity matches this repository's build configuration. AltStore
        # replaces the team, application identifiers and app groups during re-signing.
        team = "C67CF9S4VU"

        for library in sorted(app.rglob("*.dylib")):
            run("codesign", "--force", "--sign", "-", "--timestamp=none", str(library))
        for framework in sorted(app.rglob("*.framework"), key=lambda p: len(p.parts), reverse=True):
            run("codesign", "--force", "--sign", "-", "--timestamp=none", str(framework))

        bundles = sorted(app.rglob("*.appex"), key=lambda p: len(p.parts), reverse=True) + [app]
        for index, bundle in enumerate(bundles):
            bundle_info = plistlib.loads((bundle / "Info.plist").read_bytes())
            entitlements = {
                "application-identifier": team + "." + bundle_info["CFBundleIdentifier"],
                "com.apple.developer.team-identifier": team,
                "com.apple.security.application-groups": [group],
                "keychain-access-groups": [team + "." + base_id],
            }
            entitlement_file = root / ("capabilities-%d.plist" % index)
            entitlement_file.write_bytes(plistlib.dumps(entitlements))
            run("codesign", "--force", "--sign", "-", "--timestamp=none",
                "--generate-entitlement-der", "--entitlements", str(entitlement_file), str(bundle))
            result = subprocess.run(["codesign", "-d", "--entitlements", ":-", str(bundle)],
                                    check=True, capture_output=True)
            actual = plistlib.loads(result.stdout)
            if actual.get("com.apple.security.application-groups") != [group]:
                raise ValueError("App Group was not preserved in " + str(bundle))

        run("codesign", "--verify", "--deep", "--strict", str(app))
        destination.parent.mkdir(parents=True, exist_ok=True)
        run("ditto", "-c", "-k", "--keepParent", str(root / "Payload"), str(destination.resolve()))
        print("Prepared", destination, "with App Group", group)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    prepare(args.source, args.destination)
