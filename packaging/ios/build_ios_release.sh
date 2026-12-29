#!/usr/bin/env bash
set -euo pipefail

# Build HishabFlow iOS commercial release archive (.ipa) on macOS + Xcode.
# Run from macOS host or macOS CI runner (cannot be compiled on Windows).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: iOS release builds require macOS with Xcode installed." >&2
  exit 1
fi

DART_DEFINES=()
if [[ -n "${HISHABFLOW_VENDOR_PUBKEY_B64:-}" ]]; then
  DART_DEFINES+=("--dart-define=HISHABFLOW_VENDOR_PUBKEY_B64=${HISHABFLOW_VENDOR_PUBKEY_B64}")
fi

echo "==> 1. Running static analysis and unit/widget/DB test suite..."
flutter analyze --no-pub
flutter test --no-pub

echo "==> 2. Building iOS Release IPA..."
flutter build ipa --release \
  --export-options-plist=ios/ExportOptions.plist \
  "${DART_DEFINES[@]}"

mkdir -p dist/ios
cp build/ios/ipa/*.ipa dist/ios/
shasum -a 256 dist/ios/*.ipa > dist/ios/checksums.sha256
echo "iOS release artifacts ready in dist/ios/"
