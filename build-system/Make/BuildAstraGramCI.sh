#!/bin/bash
set -euo pipefail

SOURCE_ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ARTIFACTS_DIR="$SOURCE_ROOT/build/artifacts"
BUILD_ROOT="/Users/Shared/telegram-ios"
CACHE_DIR="${ASTRAGRAM_CACHE_DIR:-$HOME/Library/Caches/AstraGram/bazel}"
CI_BUILD_NUMBER="${ASTRAGRAM_BUILD_NUMBER:-$((10000 + ${BUILD_NUMBER:-${CM_BUILD_NUMBER:-0}}))}"

cd "$SOURCE_ROOT"
python3 - <<'PY'
import json, subprocess
from pathlib import Path
required = json.loads(Path("versions.json").read_text())["xcode"]
actual = subprocess.check_output(["xcrun", "xcodebuild", "-version"], text=True)
assert actual.splitlines()[0] == "Xcode " + required, actual
source = Path("submodules/TelegramCore/Sources/Network/Network.swift").read_text()
assert source.count('"2.27.202.74"') == 8
assert '"192.168.1.100"' not in source
print(actual)
PY

python3 build-system/Make/CheckAppleBuildTools.py

git submodule update --init --recursive
mkdir -p "$BUILD_ROOT" "$ARTIFACTS_DIR" "$CACHE_DIR"
rsync -a --exclude=/build/artifacts/ "$SOURCE_ROOT/" "$BUILD_ROOT/"
cd "$BUILD_ROOT"
python3 build-system/Make/ImportCertificates.py --path build-system/fake-codesigning/certs
cat >> .bazelrc <<'EOF'
build --//Telegram:disableProvisioningProfiles
build --features=disable_legacy_signing
test --test_filter=CustomServerCompatibilityTests
test --test_output=errors
EOF
python3 - <<'PY'
from pathlib import Path
rules = Path("build-system/bazel-rules/rules_apple/apple/internal/ios_rules.bzl")
source = rules.read_text()
old = "if platform_prerequisites.platform.is_device:\n        processor_partials.append(\n            partials.provisioning_profile_partial("
new = 'if platform_prerequisites.platform.is_device and "disable_legacy_signing" not in platform_prerequisites.features:\n        processor_partials.append(\n            partials.provisioning_profile_partial('
assert source.count(old) == 6, "Unexpected rules_apple version"
rules.write_text(source.replace(old, new))
PY

python3 -u build-system/Make/Make.py --cacheDir="$CACHE_DIR" build \
    --configurationPath=build-system/appstore-configuration.json \
    --codesigningInformationPath=build-system/fake-codesigning \
    --configuration=release_arm64 --buildNumber="$CI_BUILD_NUMBER"
test -s bazel-bin/Telegram/Telegram.ipa
python3 build-system/Make/PrepareSideload.py \
    bazel-bin/Telegram/Telegram.ipa "$ARTIFACTS_DIR/AstraGram-AltStore.ipa"
unzip -t "$ARTIFACTS_DIR/AstraGram-AltStore.ipa"
python3 -u build-system/Make/Make.py --cacheDir="$CACHE_DIR" test \
    --configurationPath=build-system/appstore-configuration.json \
    --codesigningInformationPath=build-system/fake-codesigning \
    --target=//submodules/TelegramApi:TelegramApiTests
