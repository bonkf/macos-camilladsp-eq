<#
.SYNOPSIS
  Uninstall Windows Equalizer APO presets, routing, and eq-* PowerShell helpers.
.DESCRIPTION
  Restores config.txt from config.txt.pre-eq-backup (if present), deletes the
  eq-profiles\ subfolder, and removes the managed block from PowerShell profiles.
  Equalizer APO itself is left installed.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-Info([string]$Msg) { Write-Host "==> $Msg" -ForegroundColor Cyan }
function Write-Ok([string]$Msg)   { Write-Host " [OK] $Msg" -ForegroundColor Green }
function Write-Warn([string]$Msg) { Write-Host " [!]  $Msg" -ForegroundColor Yellow }

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Write-Host "Error: windows\uninstall.ps1 must be run from an Administrator PowerShell prompt." -ForegroundColor Red
  exit 1
}

$apoInstallPath = "C:\Program Files\EqualizerAPO"
$apoConfigPath  = Join-Path $apoInstallPath "config"
$regKey = "HKLM:\SOFTWARE\EqualizerAPO"
if (Test-Path $regKey) {
  $props = Get-ItemProperty -Path $regKey -ErrorAction SilentlyContinue
  if ($props -and $props.PSObject.Properties["ConfigPath"] -and $props.ConfigPath) {
    $apoConfigPath = $props.ConfigPath
  } elseif ($props -and $props.PSObject.Properties["InstallPath"] -and $props.InstallPath) {
    $apoConfigPath = Join-Path $props.InstallPath "config"
  }
}

$profileRoot  = Join-Path $apoConfigPath "eq-profiles"
$mainConfig   = Join-Path $apoConfigPath "config.txt"
$backupConfig = Join-Path $apoConfigPath "config.txt.pre-eq-backup"

if (Test-Path $backupConfig) {
  Write-Info "Restoring original config.txt from backup..."
  Move-Item -Path $backupConfig -Destination $mainConfig -Force
  Write-Ok "Restored $mainConfig"
} elseif (Test-Path $mainConfig) {
  $text = [System.IO.File]::ReadAllText($mainConfig, $Utf8NoBom)
  if ($text.Contains("# Managed by macos-camilladsp-eq (windows/install.ps1)")) {
    [System.IO.File]::WriteAllText($mainConfig, "# Cleared by macos-camilladsp-eq windows/uninstall.ps1`r`n", $Utf8NoBom)
    Write-Ok "Cleared managed Include from $mainConfig"
  }
}

if (Test-Path $profileRoot) {
  Write-Info "Removing $profileRoot..."
  Remove-Item -Path $profileRoot -Recurse -Force
  Write-Ok "Removed $profileRoot"
} else {
  Write-Warn "$profileRoot already absent"
}

$markerStart = "# >>> macos-camilladsp-eq (Windows) >>>"
$markerEnd   = "# <<< macos-camilladsp-eq (Windows) <<<"
$blockRegex  = "(\r?\n)*" + [regex]::Escape($markerStart) + "[\s\S]*?" + [regex]::Escape($markerEnd) + "(\r?\n)*"

$docsDir = [Environment]::GetFolderPath("MyDocuments")
$candidates = @(
  $PROFILE,
  (Join-Path $docsDir "WindowsPowerShell\Microsoft.PowerShell_profile.ps1"),
  (Join-Path $docsDir "PowerShell\Microsoft.PowerShell_profile.ps1")
) | Where-Object { $_ } | Select-Object -Unique

foreach ($profPath in $candidates) {
  if (-not (Test-Path $profPath)) { continue }
  $existing = [System.IO.File]::ReadAllText($profPath, $Utf8NoBom)
  if ($existing -match [regex]::Escape($markerStart)) {
    $cleaned = [regex]::Replace($existing, $blockRegex, "`r`n").Trim()
    $out = if ([string]::IsNullOrEmpty($cleaned)) { "" } else { $cleaned + "`r`n" }
    [System.IO.File]::WriteAllText($profPath, $out, $Utf8NoBom)
    Write-Ok "Removed eq-* helpers from $profPath"
  }
}

Write-Host ""
Write-Ok "Uninstall complete (Equalizer APO itself remains installed; remove via Windows Settings if desired)."
