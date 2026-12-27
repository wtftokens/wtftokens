# Dot-sourced only from desktop.ps1 on the disposable private VM.
if (!$profileRoot -or !$proc.HasExited -or $env:GITHUB_REPOSITORY -ne 'YOUR-ORG/YOUR-PRIVATE-QA-REPO' -or
    $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:GITHUB_ACTIONS -ne 'true') {
    throw 'Requires private desktop acceptance'
}
$env:CODEX_HOME = "$profileRoot\BudgetCodex"
$env:CLAUDE_CONFIG_DIR = "$profileRoot\BudgetClaude"
New-Item -Type Directory "$env:CODEX_HOME\sessions","$env:CLAUDE_CONFIG_DIR\projects\demo" | Out-Null
function SeedBudget([string]$phase) {
    python windows/tests/budget_fixture.py $app $phase
    if ($LASTEXITCODE) { throw 'Synthetic usage failed' }
}
function SavedBudget($source) {
    $data = (Get-Item $prefs).GetValue("WeeklyBudgets.v1.$source")
    if ($null -eq $data) { return $null }
    $text = [Text.Encoding]::UTF8.GetString($data)
    if ($text -match 'Orchard|Meadow') { throw 'Title in budget settings' }
    $plans = @($text | ConvertFrom-Json | ForEach-Object { $_ })
    if ($plans.Count -ne 1 -or $plans[0].Limit -ne 5) { throw 'Expected one 5% plan' }
    return $plans[0]
}
function VerifyPlan($source, $prior, $handled) {
    $row = SavedBudget $source
    if (!$row -or $row.Id -ne $prior.Id -or $row.Start -ne $prior.Start -or
        $row.Reset -ne $prior.Reset -or $row.Handled -ne $handled) { throw "Unexpected $source budget after restart" }
}
function ArmBudget($name) {
    Press 'Usage by chat'
    Press $name
    Press '5%'
    $null = Control "5% of your week $dot Waiting for a weekly update"
    Press 'Back'
}
SeedBudget initial
$proc = Start-Process $app -PassThru
ArmBudget 'Orchard'
Press 'Claude Code'
Press 'Connect'
$null = Control 'Disconnect'
SeedBudget connect
Press 'Refresh'
$null = Control '80% left'
ArmBudget 'Meadow'
$beforeCodex = SavedBudget 'Codex'
$beforeClaude = SavedBudget 'Claude'
if (!$beforeCodex -or !$beforeClaude -or $beforeCodex.Handled -or $beforeClaude.Handled) { throw 'Budget was not armed' }
Press 'Settings'
Press "Codex $dot Enable Autonomous"
Press "Claude Code $dot Enable Autonomous"
$null = Control "Claude Code $dot Switch to Shadow"
SeedBudget before
QuitTray
# Both saved plans must remain pending after 20 -> 24 -> 23 -> 24.
SeedBudget correct
$proc = Start-Process $app -PassThru
Press 'Usage by chat'
$null = Control "About 4% of your week $dot 5% budget"
VerifyPlan 'Codex' $beforeCodex $false
Press 'Claude Code'
$null = Control "About 4% of your week $dot 5% budget"
VerifyPlan 'Claude' $beforeClaude $false
SeedBudget before
Press 'Settings'
QuitTray
Write-Host 'Both 5% budgets retained after correction and restart'
# Only the next new high should produce a crossing.
SeedBudget cross
$proc = Start-Process $app -PassThru
$null = Control '5% budget reached'
$null = Control "Orchard $dot Estimate only $dot No pause"
$null = Control 'Open chat'
Press 'Dismiss'
VerifyPlan 'Codex' $beforeCodex $true
# Leave the other provider unselected to exercise its 30-second timer.
$null = Control "Meadow $dot Estimate only $dot No pause" $true 45
Press 'Dismiss'
VerifyPlan 'Claude' $beforeClaude $true
SeedBudget deliver
Press 'Alerts'
$null = Control "Orchard $dot Estimate only $dot No pause"
$null = Control "Meadow $dot Estimate only $dot No pause"
Press 'Back'
Press 'Settings'
QuitTray
SeedBudget rebound
$proc = Start-Process $app -PassThru
Press 'Usage by chat'
$null = Control "About 5% of your week $dot 5% budget"
VerifyPlan 'Codex' $beforeCodex $true
SeedBudget after
Press 'Remove'
$null = Control 'Orchard'
if (SavedBudget 'Codex') { throw 'Removed plan survived' }
Press 'Claude Code'
$null = Control "About 5% of your week $dot 5% budget"
VerifyPlan 'Claude' $beforeClaude $true
Press 'Alerts'
$null = Control 'No alerts yet.'
Press 'Back'
Press 'Settings'
Press "Codex $dot Switch to Shadow"
Press "Claude Code $dot Switch to Shadow"
$null = Control "Claude Code $dot Enable Autonomous"
SeedBudget off
QuitTray
# Move only the synthetic plan's reset into the past, without changing the VM clock.
$beforeClaude.Reset = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - 1
$bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject @($beforeClaude) -Compress))
Set-ItemProperty -Path $prefs -Name 'WeeklyBudgets.v1.Claude' -Value $bytes
$proc = Start-Process $app -PassThru
$null = Control 'Usage by chat'
if ((SavedBudget 'Claude') -or (SavedBudget 'Codex')) { throw 'Removed or expired plan restored' }
Press 'Settings'
QuitTray
Write-Host 'Both budget bars, background polling, registry, restart, deduplication, removal and reset passed'
