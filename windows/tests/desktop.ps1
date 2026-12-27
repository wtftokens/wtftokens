# Only exercise a fresh Windows account on our disposable private Actions VM.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_REPOSITORY -ne 'YOUR-ORG/YOUR-PRIVATE-QA-REPO' -or
    $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:GITHUB_ACTIONS -ne 'true') {
    throw 'Requires the isolated GitHub-hosted Windows job'
}
$folder = "$env:LOCALAPPDATA\Programs\wtftokens"
$app = "$folder\wtftokens.exe"
$link = Join-Path ([Environment]::GetFolderPath('Programs')) 'wtftokens.lnk'
$prefs = 'HKCU:\Software\wtftokens'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
function LoginValue { (Get-ItemProperty $run -ErrorAction SilentlyContinue).wtftokens }
if ((Test-Path $folder) -or (Test-Path $link) -or (Test-Path $prefs) -or
    (Test-Path "$env:LOCALAPPDATA\wtftokens") -or (LoginValue)) { throw 'Expected a fresh profile' }
$profileRoot = Join-Path $env:RUNNER_TEMP "Synthetic profile $(New-Guid)"
$env:CLAUDE_CONFIG_DIR = "$profileRoot\Claude"
$env:CODEX_HOME = "$profileRoot\Codex"
New-Item -Type Directory "$env:CLAUDE_CONFIG_DIR\projects","$env:CODEX_HOME\sessions" | Out-Null
$config = "$env:CLAUDE_CONFIG_DIR\settings.json"
Set-Content $config '{"theme":"dark"}' -Encoding ASCII
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
function Control($label, $enabled = $true, $seconds = 18) {
    $byProcess = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, [int]$proc.Id)
    $byName = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::NameProperty, $label)
    $deadline = [datetime]::UtcNow.AddSeconds($seconds)
    do {
        if ($proc.HasExited) { throw "Process exited before $label with code $($proc.ExitCode)" }
        $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll('Children', $byProcess)
        foreach ($window in $windows) {
            try {
                $item = $window.FindFirst('Descendants', $byName)
                if ($item -and $item.Current.IsEnabled -eq $enabled) { return $item }
            } catch [System.Windows.Automation.ElementNotAvailableException] {}
        }
        Start-Sleep -Milliseconds 150
    } while ([datetime]::UtcNow -lt $deadline)
    throw "Missing $label in $($windows.Count) process windows"
}
function Press($label) {
    Write-Host "Checking $label"
    (Control $label).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Toggle($label) {
    (Control $label).GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Toggle()
}
function ExpectExit {
    if (!$proc.WaitForExit(15000)) { throw 'Timed out waiting for exit' }
    if ($null -eq $proc.ExitCode) { throw 'Windows did not report an exit code' }
    if ($proc.ExitCode -ne 0) { throw "Unexpected exit code $($proc.ExitCode)" }
}
function QuitTray {
    # Keep the process handle open before asking a separately launched tray
    # to quit. Windows releases the exit status with the last handle.
    $null = $proc.Handle
    Press 'Quit'
    ExpectExit
    $deadline = [datetime]::UtcNow.AddSeconds(12)
    while (Get-Process engine -ErrorAction SilentlyContinue | Where-Object Path -eq "$folder\engine.exe") {
        if ([datetime]::UtcNow -gt $deadline) { throw 'Watcher still running after Quit' }
        Start-Sleep -Milliseconds 200
    }
}
$setup = Get-Item target/windows/*-setup.exe
$digest = (Get-FileHash $setup.FullName).Hash
if (!(Get-Content 'target/windows/Copy into Codex or Claude Code.txt' -Raw).Contains($digest.ToLowerInvariant())) {
    throw 'Prompt digest mismatch'
}
$proc = Start-Process $setup.FullName -PassThru
Press 'Cancel'
ExpectExit
if ((Test-Path $folder) -or (Test-Path $link)) { throw 'Cancel changed the user profile' }
$proc = Start-Process $setup.FullName -PassThru
Press 'Install wtftokens'
ExpectExit
if ((Get-FileHash $app).Hash -ne $digest) { throw 'Installed app changed' }
foreach ($file in 'engine.exe','Licenses.txt') {
    if ((Get-FileHash "$folder\$file").Hash -ne (Get-FileHash "target/windows/input/$file").Hash) {
        throw 'Installed resource mismatch'
    }
}
if ((New-Object -ComObject WScript.Shell).CreateShortcut($link).TargetPath -ne $app) { throw 'Invalid shortcut' }
function FindTray {
    $deadline = [datetime]::UtcNow.AddSeconds(15)
    do {
        $tray = Get-Process wtftokens -ErrorAction SilentlyContinue | Where-Object Path -eq $app
        if ($tray) { return $tray }
        Start-Sleep -Milliseconds 200
    } while ([datetime]::UtcNow -lt $deadline)
    throw 'Tray did not launch'
}
$proc = FindTray
Toggle 'Alert me to chat budgets, unusual usage and low limits'
Toggle 'Show chat names in the menu and alerts'
Toggle 'Away Mode'
Toggle 'Open at sign-in'
Press 'Open my menu'
$null = Control 'Settings'
if ((Get-ItemProperty $prefs).Away -ne 1 -or (LoginValue) -ne ('"' + $app + '" --background')) {
    throw 'Onboarding settings were not applied'
}
Press 'Settings'
Toggle 'Open at sign-in'
Press 'Save settings'
# Check a real notification from a new provider reading, independently of Preview.
@'
from datetime import datetime, timezone
import json, os, time
from pathlib import Path
limit = {"window_minutes": 300, "used_percent": 93, "resets_at": int(time.time()) + 600}
event = {"timestamp": datetime.now(timezone.utc).isoformat(), "type": "event_msg",
         "payload": {"type":"token_count", "rate_limits":{"primary":limit}}}
(Path(os.environ["CODEX_HOME"])/"sessions/test.jsonl").write_text(json.dumps(event)+"\n")
'@ | python -
if ($LASTEXITCODE) { throw 'Failed to seed Codex' }
$null = Control '7% of your 5-hour limit left'
Press 'Dismiss'
Press 'Alerts'
$null = Control '7% of your 5-hour limit left'
Press 'Back'
$null = Control '7% left'
Press 'Refresh'
$null = Control '7% left'
Press 'Usage by chat'
$null = Control 'Last hour'
Press 'Yesterday'
$null = Control 'No activity recorded for this period.'
Press 'All time'
Press 'Today'
Press 'Back'
Press 'Weekly comparison'
$null = Control 'Last 7 days'
$null = Control '7 days before'
Press 'How we count'
$null = Control 'Excludes reused text. Your plan may count usage differently.'
Press 'Back'
Press 'Spikes and retries'
$null = Control 'Nothing to review for this period.'
Press 'Back'
Press 'Claude Code'
Press 'Connect'
$null = Control 'Disconnect'
if ((Get-Content $config -Raw | ConvertFrom-Json).statusLine.command -notlike '*--claude-line*') { throw 'Missing command' }
@'
import json, os, subprocess, sys, time
from pathlib import Path
from datetime import datetime, timedelta, timezone
uid = "12345678-1234-4321-8123-000000000001"
folder = Path(os.environ["CLAUDE_CONFIG_DIR"])/"projects/demo"
folder.mkdir(exist_ok=True)
rows = [{"type":"assistant", "sessionId":uid,
         "timestamp":(datetime.now(timezone.utc)-timedelta(days=days)).isoformat(),
         "message":{"id":str(days),"usage":{"input_tokens":amount,"output_tokens":50}}}
        for days, amount in [(8,300),(1,60000)]]
rows.append({"type":"custom-title", "sessionId":uid, "customTitle":"Garden planner"})
(folder/(uid+".jsonl")).write_text("".join(json.dumps(r)+"\n" for r in rows))
sample = {"private":"do-not-retain", "rate_limits":{
    key: {"used_percentage": used, "resets_at": int(time.time())+(172800 if key=="seven_day" else 3600)}
    for key,used in [("five_hour", 63), ("seven_day", 94)]}}
out = subprocess.run([sys.argv[1], "--claude-line"], input=json.dumps(sample).encode(),
                     capture_output=True, timeout=12, check=True)
assert b"5h 37% left" in out.stdout and b"Week 6% left" in out.stdout and not out.stderr
history = (Path(os.environ["LOCALAPPDATA"])/"wtftokens/usage.json").read_bytes()
assert len(json.loads(history)) == 2 and b"do-not-retain" not in history+out.stdout
'@ | python - $app
if ($LASTEXITCODE) { throw 'Status pipe failed' }
Press 'Refresh'
$null = Control '37% left'
$null = Control '6% left'
$null = Control '6% of your weekly limit left'
Press 'Dismiss'
$dot = [char]0x00b7
Press "Daily guide $dot 3% per day"
$null = Control "To last until reset $dot 3% per day"
Press 'Usage by chat'
$null = Control 'No activity recorded for this period.'
Press 'Yesterday'
Press 'Garden planner'
$null = Control 'Open chat'
Press 'Refresh'
$null = Control 'Open chat'
Press 'Back'
Press 'Weekly comparison'
$null = Control '7 days before'
Press 'Garden planner'
$null = Control "Week before $dot 350 tokens"
Press 'Back'
Press 'Usage spikes'
$null = Control 'Nothing to review for this period.'
Press 'All time'
Press 'Garden planner'
$null = Control 'Open chat'
Press 'Back'
Press 'Settings'
Press 'Disconnect'
$null = Control 'Disconnected. Reconnect from the Claude Code tab.'
Press 'Back'
$null = Control 'Connect'
$after = Get-Content $config -Raw | ConvertFrom-Json
if ($after.theme -ne 'dark' -or $after.statusLine -or (LoginValue)) { throw 'Unexpected settings' }
Press 'Settings'
Press 'Preview alert'
$null = Control 'Above your usual usage'
Press 'Dismiss'
QuitTray
# A second setup must leave an existing installation alone.
$stamp = (Get-Item $app).LastWriteTimeUtc
$proc = Start-Process $setup.FullName -PassThru
Press 'Install wtftokens'
$null = Control 'Installation stopped' $false
Press 'Close'
ExpectExit
if ((Get-Item $app).LastWriteTimeUtc -ne $stamp) { throw 'Setup overwrote the existing installation' }
Start-Process -FilePath $link
$proc = FindTray
Press 'Settings'
QuitTray
. (Join-Path $PSScriptRoot 'budget-desktop.ps1')
Write-Host 'Installed desktop acceptance passed'
