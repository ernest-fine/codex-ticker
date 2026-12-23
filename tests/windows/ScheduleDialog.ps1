using namespace System.Windows.Automation

param([Parameter(Mandatory)][long]$WindowHandle)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$window = [AutomationElement]::FromHandle([IntPtr]$WindowHandle)

function Get-TickerPattern([string]$Name, [AutomationPattern]$Pattern) {
    $condition = [PropertyCondition]::new([AutomationElement]::NameProperty, $Name)
    $timeout = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        foreach ($item in $window.FindAll([TreeScope]::Descendants, $condition)) {
            $control = $null
            if ($item.Current.IsEnabled -and $item.TryGetCurrentPattern($Pattern, [ref]$control)) {
                return $control
            }
        }
        Start-Sleep -Milliseconds 100
    } while ($timeout.Elapsed.TotalSeconds -lt 8)
    throw "Could not operate '$Name' in the demo window."
}

function Invoke-TickerButton([string]$Name) {
    (Get-TickerPattern $Name ([InvokePattern]::Pattern)).Invoke()
    if ($Name -in "Save", "Cancel") {
        $condition = [PropertyCondition]::new([AutomationElement]::NameProperty, "I work all day")
        $timeout = [System.Diagnostics.Stopwatch]::StartNew()
        while ($window.FindFirst([TreeScope]::Descendants, $condition)) {
            if ($timeout.Elapsed.TotalSeconds -gt 8) { throw "The dialog did not close after $Name." }
            Start-Sleep -Milliseconds 100
        }
    }
}

function Select-TickerTab([string]$Name) {
    (Get-TickerPattern $Name ([SelectionItemPattern]::Pattern)).Select()
}

# The packaged app runs in demo mode, with a fresh in-memory schedule.
Invoke-TickerButton "Edit schedule"
$day = Get-TickerPattern "Saturday" ([TogglePattern]::Pattern)
$before = $day.Current.ToggleState
$day.Toggle()
Select-TickerTab "Sessions"
Invoke-TickerButton "Add session"
Get-TickerPattern "Session 3 name" ([ValuePattern]::Pattern) | Out-Null
Select-TickerTab "Budget"
(Get-TickerPattern "Weekly usage target" ([RangeValuePattern]::Pattern)).SetValue(95)
Invoke-TickerButton "Save"

Invoke-TickerButton "Edit schedule"
$day = Get-TickerPattern "Saturday" ([TogglePattern]::Pattern)
if ($before -eq $day.Current.ToggleState) { throw "The workday edit was lost." }
Select-TickerTab "Sessions"
Get-TickerPattern "Session 3 name" ([ValuePattern]::Pattern) | Out-Null
Select-TickerTab "Budget"
$budget = Get-TickerPattern "Weekly usage target" ([RangeValuePattern]::Pattern)
if ($budget.Current.Value -ne 95) { throw "The budget edit was lost." }
$budget.SetValue(90)
Invoke-TickerButton "Cancel"

Invoke-TickerButton "Edit schedule"
Select-TickerTab "Budget"
$budget = Get-TickerPattern "Weekly usage target" ([RangeValuePattern]::Pattern)
if ($budget.Current.Value -ne 95) { throw "Cancel changed the saved budget." }
(Get-TickerPattern "I work all day" ([TogglePattern]::Pattern)).Toggle()
Invoke-TickerButton "Save"

# A continuous plan should open on the editable Budget tab, with the saved hours intact.
Invoke-TickerButton "Edit schedule"
$budget = Get-TickerPattern "Weekly usage target" ([RangeValuePattern]::Pattern)
if ($budget.Current.Value -ne 95) { throw "All-day mode changed the saved budget." }
$mode = Get-TickerPattern "I work all day" ([TogglePattern]::Pattern)
if ($mode.Current.ToggleState -ne [ToggleState]::On) { throw "All-day mode was not saved." }
$mode.Toggle()
Select-TickerTab "Sessions"
Get-TickerPattern "Session 3 name" ([ValuePattern]::Pattern) | Out-Null
Invoke-TickerButton "Cancel"
Write-Output "Schedule tabs saved together, Cancel preserved the budget and all-day mode retained sessions."
