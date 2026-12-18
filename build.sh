#!/bin/zsh
set -euo pipefail
cd -- "${0:A:h}"
build_dir=$(mktemp -d "${TMPDIR:-/tmp}/codex-ticker-build.XXXXXXXX")
trap 'rm -rf -- "$build_dir"' EXIT
app="$build_dir/Codex Ticker.app"
identity="${CODE_SIGN_IDENTITY:--}"
widget="$app/Contents/PlugIns/CodexTickerWidget.appex"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$widget/Contents/MacOS"
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp Widgets/Info.plist "$widget/Contents/Info.plist"
for key in CFBundleShortVersionString CFBundleVersion; do
    plutil -insert "$key" -string "$(plutil -extract "$key" raw Info.plist)" "$widget/Contents/Info.plist"
done
swiftc -O -target "$(uname -m)-apple-macosx14.0" -parse-as-library -application-extension \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -module-cache-path "$build_dir/modules" QuotaProgress.swift WidgetSnapshot.swift Widgets/*.swift \
    -o "$widget/Contents/MacOS/CodexTickerWidget"
/usr/bin/codesign --force --sign "$identity" --timestamp=none --entitlements Widgets/Widget.entitlements "$widget"
swiftc -O -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path "$build_dir/modules" \
    Advice.swift BudgetNotifications.swift BudgetWarning.swift CodexTicker.swift Dashboard.swift \
    Controls.swift MenuBarStatus.swift Pacing.swift ScheduleEditor.swift Telemetry.swift \
    QuotaProgress.swift WidgetPublisher.swift WidgetSnapshot.swift Widgets/QuotaWidgetView.swift \
    -o "$app/Contents/MacOS/CodexTicker"
/usr/bin/codesign --force --sign "$identity" --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
if [[ -d 'Codex Ticker.app' ]]; then
    mv -- 'Codex Ticker.app' "$build_dir/previous.app"
fi
mv -- "$app" .
