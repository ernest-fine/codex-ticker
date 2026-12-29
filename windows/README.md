# Codex Ticker for Windows

1. Pick **x64** for an Intel or AMD Windows PC, or **ARM64** for a Windows on Arm PC. Windows lists its system type under **Settings → System → About**.
2. Extract the ZIP and run `CodexTicker.exe` from that folder. Keep the other extracted files with it.
3. Sign in to Codex on that PC, then click **Refresh** in Codex Ticker.

Codex Ticker uses WinUI 3 on Windows 11 and follows Windows light or dark mode. Session and reset times use your computer’s local time zone.

## Using the tracker

Open **Edit schedule** to choose your workdays, sessions and budget. Switch between tabs and choose **Save** once to apply your changes. **Cancel** discards schedule edits.

In **Budget**, set your **Weekly usage target** from 1% to 100%. The default is 100%. A 90% target leaves 10% in reserve at the end of the last session. Turn on **I work all day** to pace usage continuously until reset without session budgets. Turn it off to resume your saved schedule. These settings affect guidance and alerts. Codex still reports your full account usage.

- The session headline shows how much of the opening session allowance you’ve used beside the target by now. The bar is green through the target, amber up to 10% over it, and red above that. The allowance includes unused quota from earlier shifts.
- The tray icon shows a compact quota bar. Hover for the actual and target percentages, or click for the quota card. It follows **Session / Weekly** and **Used / Left** in the dashboard. Right-click the icon to open the dashboard or quit.
- In **Edit schedule → Schedule**, choose your regular workdays and session hours. Choose **Edited days** to set different hours for each day, or **Entire week** to apply one schedule to all seven days.
- Under **Days off**, select a date to skip it without changing your regular week. Remove a date to include it again.
- **Set reset target** sets a planning deadline. Redeem the reset in Codex.
- **Weekly quota** puts actual usage beside the target by now. The progress bar marks that target for the selected work days.
- Choose **Session** or **Weekly** in the quota card. Use **Used** or **Left** to choose how the app shows quota and targets.
- The dashboard shows when to keep your pace, slow down or pause. **Session advice** and **Weekly advice** identify which budget needs attention. Ticker can also tell you to slow down when a fresh reading puts your session or weekly target within 30 minutes. Use **More options → Send test notification** to check that Windows can show alerts.

Settings and observed quota history stay in `%LOCALAPPDATA%\Codex Ticker`. The Windows edition keeps its own local schedule and preferences.

If the tracker can only see local history, make sure the native Windows Codex CLI is available or set `CODEX_TICKER_CODEX` to the full path of its `codex.exe`. A WSL-only or remote installation has separate session storage. `CodexTicker.exe --demo` opens a sample dashboard.

[Codex on Windows](https://learn.chatgpt.com/docs/app/windows) · [.NET on Windows](https://learn.microsoft.com/en-us/dotnet/core/install/windows)
