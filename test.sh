#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" == "--dmg" && ( "$#" -ne 3 || ! -f "${2:-}" ) ]]; then
    echo "Usage: ./test.sh --dmg path/to/Orbit-X.Y.Z-arm64.dmg X.Y.Z" >&2
    exit 1
fi
mkdir -p out .build
bin="$(mktemp -d "$PWD/.build/checks.XXXXXX")"
flags=(-parse-as-library -target arm64-apple-macos14.0 -swift-version 6 -warnings-as-errors -j 4)
swiftc "${flags[@]}" Readers/{ReaderHTTP,ReleaseProbe,ReleaseDownload}.swift Tests/ReleaseChecks.swift -o "$bin/releases"
swiftc "${flags[@]}" Readers/{ReaderHTTP,CodeAPIBalance}.swift Tests/CodeAPIChecks.swift -o "$bin/codeapi"
swiftc "${flags[@]}" Readers/{ReaderHTTP,ReleaseProbe,ReleaseDownload}.swift App/{UpdateSwap,OrbitUpdate,WidgetRecovery}.swift Tests/UpdateChecks.swift -o "$bin/update"
swiftc "${flags[@]}" App/{UpdateSwap,WidgetRecovery}.swift Tooling/OrbitRelaunch.swift -o "$bin/OrbitRelaunch"
swiftc "${flags[@]}" App/{UpdateSwap,WidgetRecovery}.swift Tests/WidgetRecoveryChecks.swift -o "$bin/widgetRecovery"
swiftc "${flags[@]}" Shared/*.swift Readers/SessionMeter.swift Tests/MeterChecks.swift -o "$bin/meter"
swiftc "${flags[@]}" Shared/*.swift Readers/AllowanceProbe.swift Tests/AllowanceChecks.swift -o "$bin/probe"
swiftc "${flags[@]}" Shared/*.swift Readers/{AllowanceProbe,ReaderHTTP,CursorUsage,UsageHistory}.swift Tests/CursorUsageChecks.swift -o "$bin/cursor"
swiftc "${flags[@]}" Shared/*.swift Readers/UsageHistory.swift Tests/HistoryChecks.swift -o "$bin/history"
swiftc "${flags[@]}" Shared/*.swift Readers/AntigravityStatus.swift Tests/StatusChecks.swift -o "$bin/status"
swiftc "${flags[@]}" Shared/*.swift Readers/{AllowanceProbe,GrokAllowance,GrokDashboard}.swift Tests/GrokAllowanceChecks.swift -o "$bin/grokQuota"
swiftc "${flags[@]}" Shared/*.swift Readers/GrokMeter.swift Tests/GrokChecks.swift -o "$bin/grok"
swiftc "${flags[@]}" Shared/*.swift Readers/AntigravityMeter.swift Tests/AntigravityChecks.swift -o "$bin/agyMeter"
swiftc "${flags[@]}" Shared/*.swift Readers/ChatMeter.swift Tests/ChatMeterChecks.swift -o "$bin/ChatMeter"
swiftc "${flags[@]}" Shared/*.swift Readers/DatabaseMeter.swift Tests/DatabaseMeterChecks.swift -o "$bin/DatabaseMeter"
swiftc "${flags[@]}" Shared/*.swift Readers/PiMeter.swift Tests/PiMeterChecks.swift -o "$bin/PiMeter"
swiftc "${flags[@]}" Shared/*.swift Readers/ToolActivity.swift Tests/ToolActivityChecks.swift -o "$bin/ToolActivity"
swiftc "${flags[@]}" Shared/*.swift Readers/*.swift App/{AnimatedIcon,Beacons,Kitten,Options,CompactItem,Console,Balance,BalanceSettings,Settings,SettingsControls,VersionCheck,Panel,UpdateSwap,OrbitUpdate,WidgetRecovery}.swift Tests/ShellChecks.swift -o "$bin/shell"
swiftc "${flags[@]}" Shared/*.swift App/{AnimatedIcon,Beacons,Kitten,Options}.swift Tests/BeaconChecks.swift -o "$bin/beacons"
swiftc "${flags[@]}" Shared/*.swift App/{AnimatedIcon,Beacons,Kitten,Options,CompactItem}.swift Tests/MenuChecks.swift -o "$bin/menu"
swiftc "${flags[@]}" -DWIDGET_CHECKS -application-extension Shared/*.swift Widget/*.swift Tests/WidgetChecks.swift -o "$bin/widget"
"$bin/releases"
"$bin/codeapi"
"$bin/update" "$@"
"$bin/widgetRecovery"
"$bin/meter"
TZ=America/Los_Angeles "$bin/meter"
TZ=Asia/Kathmandu "$bin/meter"
"$bin/probe"
"$bin/cursor"
TZ=Asia/Kathmandu "$bin/cursor"
"$bin/history"
"$bin/status"
"$bin/grokQuota"
"$bin/grok"
"$bin/agyMeter"
"$bin/ChatMeter"
"$bin/DatabaseMeter"
"$bin/PiMeter"
"$bin/ToolActivity"
"$bin/shell"
"$bin/beacons"
"$bin/menu"
if [[ -z "${WIDGET_PREVIEWS:-}" ]]; then
    mkdir -p "$bin/preview"
    WIDGET_PREVIEWS="$bin/preview" "$bin/widget"
    cp "$bin/preview/gallery-systemMedium-360-light.png" out/Medium.png
    cp "$bin/preview/gallery-systemLarge-360-light.png" out/Large.png
else
    "$bin/widget"
fi
if [[ "${1:-}" == "--live" ]]; then
    "$bin/releases" --live
    "$bin/meter" --live
    "$bin/history" --live
    "$bin/status" --live
    "$bin/grok" --live
    "$bin/grokQuota" --live
    "$bin/agyMeter" --live
    "$bin/ChatMeter" --live
    "$bin/DatabaseMeter" --live
    "$bin/PiMeter" --live
    "$bin/ToolActivity" --live
    env PATH=/usr/bin:/bin:/usr/sbin:/sbin "$bin/probe" --live
fi
