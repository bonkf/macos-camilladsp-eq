<#
.SYNOPSIS
  Install Windows Equalizer APO presets, device-scoped routing, and eq-* CLI helpers.
.EXAMPLE
  # Run from an Administrator PowerShell prompt inside the repo's windows\ folder:
  .\install.ps1 -Machine ally
  .\install.ps1 -Machine gaming-pc
#>
[CmdletBinding()]
param(
  [ValidateSet("", "ally", "gaming-pc", "custom")]
  [string]$Machine = "",

  [string]$User = "",

  [switch]$Rebind,

  [switch]$SkipProfile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoWinDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)

function Write-Info([string]$Msg) { Write-Host "==> $Msg" -ForegroundColor Cyan }
function Write-Ok([string]$Msg)   { Write-Host " [OK] $Msg" -ForegroundColor Green }
function Write-Warn([string]$Msg) { Write-Host " [!]  $Msg" -ForegroundColor Yellow }

# 1. Require elevation once (writes config.txt and grants user Modify ACL on eq-profiles\)
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host "Error: windows\install.ps1 must be run once from an Administrator PowerShell prompt." -ForegroundColor Red
  Write-Host "Open Terminal / PowerShell as Administrator and run:" -ForegroundColor Yellow
  Write-Host "  Set-ExecutionPolicy -Scope Process Bypass; & '$($MyInvocation.MyCommand.Path)'" -ForegroundColor White
  exit 1
}

# 2. Verify Equalizer APO is installed
$apoInstallPath = "C:\Program Files\EqualizerAPO"
$apoConfigPath  = Join-Path $apoInstallPath "config"
$regKey = "HKLM:\SOFTWARE\EqualizerAPO"

if (Test-Path $regKey) {
  $props = Get-ItemProperty -Path $regKey -ErrorAction SilentlyContinue
  if ($props -and $props.PSObject.Properties["InstallPath"] -and $props.InstallPath) {
    $apoInstallPath = $props.InstallPath
  }
  if ($props -and $props.PSObject.Properties["ConfigPath"] -and $props.ConfigPath) {
    $apoConfigPath = $props.ConfigPath
  } else {
    $apoConfigPath = Join-Path $apoInstallPath "config"
  }
}

if (-not (Test-Path (Join-Path $apoInstallPath "EqualizerAPO.dll"))) {
  Write-Host "Error: Equalizer APO was not found at '$apoInstallPath'." -ForegroundColor Red
  Write-Host ""
  Write-Host "Install Equalizer APO first (official SourceForge release):" -ForegroundColor Yellow
  Write-Host "  https://sourceforge.net/projects/equalizerapo/" -ForegroundColor White
  Write-Host ""
  Write-Host "During Equalizer APO's Device Selector step:" -ForegroundColor Yellow
  Write-Host "  - ROG Ally  : tick ONLY your Schiit Modi 2 USB DAC (leave built-in Ally speakers UNCHECKED)."
  Write-Host "  - Gaming PC : tick ADAM Audio D3V and your motherboard headphone output (PC 360)."
  Write-Host "Reboot when prompted, then re-run .\install.ps1."
  exit 1
}
Write-Ok "Found Equalizer APO at $apoInstallPath"

# 3. Prepare eq-profiles\ directory and copy/validate presets + eq-ctl.ps1
$profileRoot = Join-Path $apoConfigPath "eq-profiles"
$presetsDest = Join-Path $profileRoot "presets"
$ctlDest     = Join-Path $profileRoot "eq-ctl.ps1"
$mainConfig  = Join-Path $apoConfigPath "config.txt"
$backupConfig = Join-Path $apoConfigPath "config.txt.pre-eq-backup"

Write-Info "Installing presets and eq-ctl.ps1 to $profileRoot..."
New-Item -ItemType Directory -Path $presetsDest -Force | Out-Null

$presetFiles = @(Get-ChildItem -Path (Join-Path $RepoWinDir "presets") -Filter "*.txt" -File)
if ($presetFiles.Count -eq 0) {
  Write-Error "No preset .txt files found in $(Join-Path $RepoWinDir 'presets')."
  exit 1
}

foreach ($pf in $presetFiles) {
  $lines = Get-Content -Path $pf.FullName
  $lineNo = 0
  foreach ($line in $lines) {
    $lineNo++
    $t = $line.Trim()
    if ([string]::IsNullOrEmpty($t) -or $t.StartsWith("#")) { continue }
    $valid = ($t -match '^Preamp:\s*[+-]?\d+(\.\d+)?\s*dB$') -or
             ($t -match '^Filter(\s+\d+)?:\s*(ON|OFF)\s+(PK|LSC|HSC|LS|HS|LP|HP|LPQ|HPQ|NO|AP)\s+Fc\s+\d+(\.\d+)?\s*Hz(\s+Gain\s+[+-]?\d+(\.\d+)?\s*dB)?(\s+Q\s+\d+(\.\d+)?)?$')
    if (-not $valid) {
      Write-Error "Preset syntax validation failed in $($pf.Name):$lineNo -> '$t'"
      exit 1
    }
  }
  $destPath = Join-Path $presetsDest $pf.Name
  [System.IO.File]::WriteAllText($destPath, ($lines -join "`r`n") + "`r`n", $Utf8NoBom)
}
Write-Ok "Validated and installed $($presetFiles.Count) Equalizer APO preset files"

$ctlSrc = Join-Path $RepoWinDir "scripts\eq-ctl.ps1"
$ctlText = [System.IO.File]::ReadAllText($ctlSrc, $Utf8NoBom)
[System.IO.File]::WriteAllText($ctlDest, $ctlText, $Utf8NoBom)
Write-Ok "Installed $ctlDest"

# 4. Grant daily user Modify ACL on eq-profiles\ (and guarantee LOCAL SERVICE Read)
$targetUser = if (-not [string]::IsNullOrWhiteSpace($User)) {
  $User
} else {
  [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
}

Write-Info "Configuring ACLs on $profileRoot for '$targetUser' (non-admin daily toggling) and LOCAL SERVICE..."
$acl = Get-Acl -Path $profileRoot
$inheritFlags = [System.Security.AccessControl.InheritanceFlags]"ContainerInherit, ObjectInherit"
$propFlags    = [System.Security.AccessControl.PropagationFlags]::None

$userRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
  $targetUser,
  [System.Security.AccessControl.FileSystemRights]::Modify,
  $inheritFlags,
  $propFlags,
  [System.Security.AccessControl.AccessControlType]::Allow
)
$localSvcSid = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::LocalServiceSid, $null)
$svcRule = New-Object System.Security.AccessControl.FileSystemAccessRule(
  $localSvcSid,
  [System.Security.AccessControl.FileSystemRights]::ReadAndExecute,
  $inheritFlags,
  $propFlags,
  [System.Security.AccessControl.AccessControlType]::Allow
)

$acl.SetAccessRule($userRule)
$acl.SetAccessRule($svcRule)
Set-Acl -Path $profileRoot -AclObject $acl
Write-Ok "ACLs applied (daily eq-toggle / eq-compare run without UAC prompts)"

# 5. Back up original config.txt once, then route config.txt -> eq-profiles\active.txt
$managedHeader = "# Managed by macos-camilladsp-eq (windows/install.ps1)"
if (Test-Path $mainConfig) {
  $existingMain = [System.IO.File]::ReadAllText($mainConfig, $Utf8NoBom)
  if (-not $existingMain.Contains($managedHeader) -and -not (Test-Path $backupConfig)) {
    Copy-Item -Path $mainConfig -Destination $backupConfig -Force
    Write-Ok "Backed up original config.txt -> $backupConfig"
  }
}

$managedMain = @(
  $managedHeader
  "# Original config.txt backed up to config.txt.pre-eq-backup"
  "Include: eq-profiles\active.txt"
  ""
) -join "`r`n"
[System.IO.File]::WriteAllText($mainConfig, $managedMain, $Utf8NoBom)
Write-Ok "Wired $mainConfig -> eq-profiles\active.txt"

# 6. Configure machine-specific device bindings (idempotent unless -Rebind is passed)
$bindingsFile = Join-Path $profileRoot "bindings.json"
$needsInit = $Rebind -or (-not (Test-Path $bindingsFile))

if ($needsInit) {
  if ([string]::IsNullOrWhiteSpace($Machine)) {
    Write-Host ""
    Write-Host "Select this Windows machine's role:" -ForegroundColor Cyan
    Write-Host "  [1] ally      - ROG Ally (Couch: Schiit Modi 2 -> Audeze LCD-2 Classic)"
    Write-Host "  [2] gaming-pc - Gaming PC (Desk: ADAM Audio D3V + Sennheiser PC 360 G4ME)"
    Write-Host "  [3] custom    - Empty bindings (configure manually later via 'eq-bind')"
    $pick = (Read-Host "Choice [1/2/3]").Trim()
    $Machine = switch ($pick) {
      "1" { "ally" }
      "2" { "gaming-pc" }
      "3" { "custom" }
      default { "custom" }
    }
  }

  Write-Info "Initializing bindings for machine role: $Machine"
  $initCfg = [PSCustomObject]@{
    machine  = $Machine
    bindings = @()
  }
  [System.IO.File]::WriteAllText($bindingsFile, ($initCfg | ConvertTo-Json -Depth 5) + "`r`n", $Utf8NoBom)

  if ($Machine -eq "ally") {
    & $ctlDest bind lcd2c "Schiit"
    Write-Warn "Reminder: on ROG Ally, keep Equalizer APO UNCHECKED on built-in Realtek speakers."
  } elseif ($Machine -eq "gaming-pc") {
    & $ctlDest bind d3v "D3V"
    Write-Host ""
    Write-Info "Select the motherboard onboard playback endpoint for Sennheiser PC 360 G4ME"
    Write-Host "(Press Enter to skip and bind later with 'eq-bind pc360')" -ForegroundColor DarkGray
    & $ctlDest bind pc360
  } else {
    [System.IO.File]::WriteAllText((Join-Path $profileRoot "active.txt"), "# No devices bound yet. Run 'eq-bind' to attach presets.`r`n", $Utf8NoBom)
    Write-Ok "Initialized empty bindings; run 'eq-bind' whenever ready"
  }
} else {
  Write-Ok "Preserved existing device bindings in $bindingsFile (use -Rebind to reconfigure)"
  & $ctlDest apply
}

# 7. Install eq-* PowerShell helper functions idempotently
if (-not $SkipProfile) {
  $markerStart = "# >>> macos-camilladsp-eq (Windows) >>>"
  $markerEnd   = "# <<< macos-camilladsp-eq (Windows) <<<"
  $helperBlock = @"
$markerStart
function eq-status   { & "$ctlDest" status @args }
function eq-devices  { & "$ctlDest" devices @args }
function eq-bind     { & "$ctlDest" bind @args }
function eq-unbind   { & "$ctlDest" unbind @args }
function eq-toggle   { & "$ctlDest" toggle @args }
function eq-ab       { & "$ctlDest" ab @args }
function eq-compare  { & "$ctlDest" compare @args }
function eq-on       { & "$ctlDest" on @args }
function eq-off      { & "$ctlDest" off @args }
function eq-raw      { & "$ctlDest" raw @args }
function eq-selector { & "$ctlDest" selector @args }
$markerEnd
"@

  $docsDir = [Environment]::GetFolderPath("MyDocuments")
  $rawTargets = @()
  if ($PROFILE) { $rawTargets += [string]$PROFILE }
  $rawTargets += (Join-Path $docsDir "WindowsPowerShell\Microsoft.PowerShell_profile.ps1")
  $pwshDir = Join-Path $docsDir "PowerShell"
  if (Test-Path $pwshDir) {
    $rawTargets += (Join-Path $pwshDir "Microsoft.PowerShell_profile.ps1")
  }

  $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
  $profileTargets = @()
  foreach ($p in $rawTargets) {
    if (-not [string]::IsNullOrWhiteSpace($p) -and $seen.Add($p)) {
      $profileTargets += $p
    }
  }

  $blockRegex = [regex]::Escape($markerStart) + "[\s\S]*?" + [regex]::Escape($markerEnd)
  $literalReplacer = [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $helperBlock }
  foreach ($profPath in $profileTargets) {
    $profDir = Split-Path -Parent $profPath
    if (-not (Test-Path $profDir)) { New-Item -ItemType Directory -Path $profDir -Force | Out-Null }
    $existing = if (Test-Path $profPath) { [System.IO.File]::ReadAllText($profPath, $Utf8NoBom) } else { "" }
    if ($existing -match $blockRegex) {
      $updated = [regex]::Replace($existing, $blockRegex, $literalReplacer)
    } else {
      $sep = if ([string]::IsNullOrEmpty($existing)) { "" } elseif ($existing.EndsWith("`n")) { "`r`n" } else { "`r`n`r`n" }
      $updated = $existing + $sep + $helperBlock + "`r`n"
    }
    [System.IO.File]::WriteAllText($profPath, $updated, $Utf8NoBom)
    Write-Ok "Updated PowerShell profile: $profPath"
  }
}

# 8. Show live status & ExecutionPolicy check
Write-Host ""
& $ctlDest status
Write-Host ""
$userPolicy = Get-ExecutionPolicy -Scope CurrentUser
if ($userPolicy -in @("Undefined", "Restricted", "AllSigned")) {
  Write-Warn "PowerShell ExecutionPolicy for CurrentUser is '$userPolicy'. To load eq-* helpers automatically in new terminals, run once:"
  Write-Host "  Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" -ForegroundColor White
}
Write-Host "Reload your shell helpers with:  . `$PROFILE" -ForegroundColor Cyan
Write-Host "If any bound device shows 'APO MISSING!', run 'eq-selector', tick that device, and reboot." -ForegroundColor Yellow
