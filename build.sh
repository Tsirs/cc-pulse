#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="CC Pulse"
EXEC_NAME="CCPulse"
BUILD_DIR="$PROJECT_DIR/.build"
OUTPUT_DIR="/Applications"

usage() {
  cat <<'EOF'
Usage: ./build.sh [--output <dir>]

Options:
  -o, --output <dir>  Directory where "CC Pulse.app" will be assembled (default: /Applications)
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -o|--output)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: $1 requires a directory argument." >&2
        exit 1
      fi
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --output=*)
      OUTPUT_DIR="${1#*=}"
      if [[ -z "$OUTPUT_DIR" ]]; then
        echo "Error: --output requires a non-empty directory." >&2
        exit 1
      fi
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown option '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if ! command -v swiftc >/dev/null 2>&1 || ! command -v iconutil >/dev/null 2>&1; then
  echo "Error: Xcode Command Line Tools are required (swiftc / iconutil not found)." >&2
  echo "Run: xcode-select --install" >&2
  exit 1
fi

mkdir -p "$BUILD_DIR" "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
APP_BUNDLE="${OUTPUT_DIR}/${APP_NAME}.app"

echo "1/4 Generating AppIcon.icns..."
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
swift "$PROJECT_DIR/scripts/make_icon.swift" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$BUILD_DIR/AppIcon.icns"

echo "2/4 Compiling Swift sources..."
swiftc \
  -O \
  -parse-as-library \
  -target arm64-apple-macosx14.0 \
  -framework AppKit \
  -framework SwiftUI \
  -framework Combine \
  -lsqlite3 \
  "$PROJECT_DIR/Sources/Models.swift" \
  "$PROJECT_DIR/Sources/LaunchAtLoginManager.swift" \
  "$PROJECT_DIR/Sources/QuotaCollectors.swift" \
  "$PROJECT_DIR/Sources/QuotaStore.swift" \
  "$PROJECT_DIR/Sources/GlassComponents.swift" \
  "$PROJECT_DIR/Sources/NotchShape.swift" \
  "$PROJECT_DIR/Sources/NotchCompactView.swift" \
  "$PROJECT_DIR/Sources/SourceManagerView.swift" \
  "$PROJECT_DIR/Sources/FloatingHUDView.swift" \
  "$PROJECT_DIR/Sources/FloatingPanel.swift" \
  "$PROJECT_DIR/Sources/CCPulseApp.swift" \
  -o "$BUILD_DIR/$EXEC_NAME"

echo "3/4 Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_DIR/$EXEC_NAME" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$BUILD_DIR/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

echo "4/4 Ad-hoc signing..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Build complete: $APP_BUNDLE"
