#!/bin/sh
# 编译: 游戏内服务 dylib + 独立 App, 并组装 dist/MagicalPrincessTrainer.app
set -eu
DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
DIST="$DIR/dist"
APP="$DIST/MagicalPrincessTrainer.app"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 1) 游戏内服务 dylib
clang++ -dynamiclib -arch arm64 -std=c++17 -fobjc-arc -O2 \
  -mmacosx-version-min=12.0 \
  -undefined dynamic_lookup \
  -framework Foundation -framework AppKit \
  -install_name "@rpath/MagicalPrincessTrainer.dylib" \
  -o "$APP/Contents/Resources/MagicalPrincessTrainer.dylib" \
  "$DIR/trainer.mm"
codesign --force --sign - --timestamp=none "$APP/Contents/Resources/MagicalPrincessTrainer.dylib"

# 2) 独立 App
clang++ -arch arm64 -std=c++17 -fobjc-arc -O2 \
  -mmacosx-version-min=12.0 \
  -framework Foundation -framework AppKit \
  -o "$APP/Contents/MacOS/MagicalPrincessTrainer" \
  "$DIR/app/trainer_app.mm"

cp "$DIR/app/Info.plist" "$APP/Contents/Info.plist"
cp "$DIR/app/entitlements.plist" "$APP/Contents/Resources/entitlements.plist"

# 3) ad-hoc 签名整个 App
codesign --force --sign - --timestamp=none "$APP"

echo "[OK] built: $APP"
