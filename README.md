# Codex Ticker

Codex Ticker shows how much of your weekly Codex quota you’ve used and how much is available for each work session. It compares your usage with your plan and shows when to keep pace, slow down, or pause.

## Run Codex Ticker

Sign in to Codex on the computer where you’ll run the tracker.

| Platform | Download | How to run |
| --- | --- | --- |
| macOS 14 or later on Apple silicon | [macOS 1.23.21](https://github.com/ernest-fine/codex-ticker/releases/download/v1.23.21/Codex-Ticker-macOS-arm64.zip) | Extract the ZIP and open **Codex Ticker.app**. The menu bar follows the quota view you select. |
| Windows 11 on Intel or AMD | [Windows x64 1.23.21](https://github.com/ernest-fine/codex-ticker/releases/download/v1.23.21/Codex-Ticker-Windows-x64.zip) | Extract the ZIP and run `CodexTicker.exe` from the extracted folder. |
| Windows 11 on Arm | [Windows Arm64 1.23.21](https://github.com/ernest-fine/codex-ticker/releases/download/v1.23.21/Codex-Ticker-Windows-arm64.zip) | Extract the ZIP and run `CodexTicker.exe` from the extracted folder. |

The Windows ZIP includes the files the app needs. Keep them with `CodexTicker.exe`. macOS may ask you to approve the app in Privacy & Security the first time you open it. [Apple’s first-launch guidance](https://support.apple.com/en-us/102445)

Keep Codex Ticker running for background updates and notifications. Ticker checks local readings every 30 seconds during work sessions or while **I work all day** is on and refreshes about every two minutes outside them. Use **Refresh** to check manually. See the [Windows guide](windows/README.md) for tray controls and setup details.

## Plan your quota

Open **Edit schedule**. Set your workdays, session hours and days off together in **Schedule**. Choose **Budget** for your weekly target. Choose **Save** once to apply changes across both tabs. Ticker remembers your last tab even if you choose **Cancel** or restart the app.

- Turn on **I work all day** to spread your weekly target evenly across every hour until reset, including nights, weekends and days off. Ticker shows weekly usage without assigning it to sessions. Turn it off to return to your saved schedule.
- Set **Weekly usage target** from 1% to 100%. For example, 95% leaves 5% in reserve. Ticker divides the target across scheduled hours so the last session ends at 95% used. With all-day pacing, the target applies at reset. An earlier manual reset target shortens either plan.
- Both settings affect pacing and alerts. Your actual quota and Codex limits stay the same. Existing schedules default to 100% with all-day pacing off.

### Read and adjust your plan

- Use **Used** or **Left** to choose how the app shows quota and targets.
- Choose **Session** or **Weekly** in the quota card. Session shows the change since the previous reading as a percentage of your session quota when both readings are available. On macOS, the Session view uses the share of weekly quota planned for that session. Using more than planned leaves less for the next session. In **Used**, unused quota from earlier sessions shows up as **Carryover credit** until it’s spent. The dashboard and menu bar show remaining credit as a blue segment before the scheduled quota, with the target marker on the scheduled portion. **25% credit** is equivalent to **125% Left**.
- Under **Schedule → Days off**, add a date to skip its sessions and redistribute quota across the remaining scheduled hours. Past dates disappear from the editor.
- **Work sessions** defaults to **Entire week**. Editing the sessions applies the same hours to all seven days when you save. Choose **Edited days** to set individual days’ hours. The **Work sessions** table shows each session’s share of weekly quota and its end target. When the share is the same for every session in a column, it appears in the column heading.
- Choose **Save as template** to keep a named copy of the sessions on screen. Open **Templates** to see saved hours. Click a row to apply it or the pencil to edit it. **Save as template** is below the list. **Save template** updates that copy immediately and leaves your schedule draft alone. To remove the saved copy, choose **Delete template** in the template editor and confirm. Your schedule stays the same. **Apply** fills the selected day or entire-week draft. Save the schedule to use it. Templates are stored locally and are available the next time you open Ticker.
- The macOS menu bar shows your rounded reading and target by now, such as `24/28`, above the progress bar. Open its menu for the exact reading, view, target, and pacing advice.
- **Session advice** covers the current work session. **Weekly advice** forecasts how long your quota will last across the remaining work hours. You can be on track this session and still need to slow down later. The suggested reduction applies to your recent usage rate across the remaining hours.
- Ticker can notify you once per target when recent usage puts it within 30 minutes.
- Use **Set reset target** to plan for an earlier deadline. Your manual target appears first in **Weekly pacing details**, with the scheduled account reset below it. Clear the target to show only the scheduled reset. On macOS, the target also appears below the app title, and **⌘⇧R** opens the editor from either quota view. Ticker keeps your target across refreshes and restarts. If the scheduled reset comes first, Ticker uses it for pacing and keeps your target visible for the next window. Redeem the reset in Codex at the time you choose.
- **Weekly pacing details** shows the available banked reset count and earliest known expiry when Codex reports them.

Schedules and reset times use your computer’s local time zone. The app follows your computer’s light or dark appearance.

## Mac quota windows and widgets

Choose **Window → Small quota window** or **Window → Medium quota window**. Both are also available from the Ticker menu bar item. You can move each window independently and close the dashboard while keeping Ticker running.

Both sizes follow **Session** or **Weekly** and **Used** or **Left** on the dashboard. The actual and planned percentages, bar and planned marker follow the same choices as the menu bar. In Session view, unused quota from earlier sessions appears as carryover credit in **Used** and adds to the balance in **Left**. Outside a session, switch to **Weekly** to see your weekly quota.

The medium view also shows the other quota period, projected weekly usage and the date and time of your manual target or scheduled reset.

The app also includes a WidgetKit extension for both sizes. macOS can omit locally signed builds from the widget gallery. If you have a build that appears in the gallery, Control-click the desktop, choose **Edit Widgets**, and search for **Codex Ticker**. You can also add the widget to Notification Center.

Keep Ticker running for new readings. macOS controls when widgets refresh, so check **Updated** for the reading time. The widget reads only the display values and dates the app saves in a separate local preference domain.

## How quota readings work

Codex Ticker reads your signed-in account’s quota through Codex App Server. It can fall back to recent readings in the local Codex session history. The dashboard shows the source and age of the reading. Quota history, preferences, and your schedule are stored on your computer.

If Codex Ticker needs help finding the CLI, set `CODEX_TICKER_CODEX` to the full path of the native Codex executable.

## Build from source

**macOS** uses SwiftUI and the Xcode toolchain. Run this from the project root to create `Codex Ticker.app`.

```sh
./build.sh
```

The default build uses ad hoc signing. To sign both the app and widget with an existing Apple development identity, set `CODE_SIGN_IDENTITY` to its full name or fingerprint when running `./build.sh`. Check both sizes in the widget gallery after opening the app. PlugInKit registration alone does not confirm gallery availability.

Run the macOS schedule checks from the project root:

```sh
test_dir=$(mktemp -d)
swiftc BudgetWarning.swift Controls.swift Pacing.swift QuotaProgress.swift ScheduleEditor.swift Telemetry.swift tests/WorkScheduleTests.swift -o "$test_dir/work-schedule-tests"
"$test_dir/work-schedule-tests"
swiftc Advice.swift BudgetWarning.swift Controls.swift Dashboard.swift MenuBarStatus.swift Pacing.swift QuotaProgress.swift ScheduleEditor.swift Telemetry.swift tests/RecommendationTests.swift -o "$test_dir/recommendation-tests"
"$test_dir/recommendation-tests"
```

Run `./tests/manual-reset-refresh.sh` to check target persistence across refreshes and relaunches with isolated preferences and quota readings.

Run the widget checks from the project root with the same temporary test directory.

```sh
swiftc -D WIDGET_TESTS Advice.swift BudgetWarning.swift Controls.swift Dashboard.swift MenuBarStatus.swift Pacing.swift QuotaProgress.swift ScheduleEditor.swift Telemetry.swift WidgetPublisher.swift WidgetSnapshot.swift Widgets/*.swift tests/WidgetTests.swift -o "$test_dir/widget-tests"
"$test_dir/widget-tests"
```

**Windows** uses WinUI 3 and the .NET 10 SDK. On Windows, run this from the project root to create the x64 app folder.

```sh
dotnet publish windows/CodexTicker.csproj -c Release -r win-x64 --self-contained true -p:Platform=x64 -o dist/windows-x64
```

For Windows on Arm, use `-r win-arm64 -p:Platform=ARM64 -o dist/windows-arm64`.
