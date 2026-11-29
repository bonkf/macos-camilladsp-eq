<#
.SYNOPSIS
  Control script for Equalizer APO presets on Windows (ROG Ally & Gaming PC).
.DESCRIPTION
  Mirrors scripts/eq-ctl.sh from macOS: device-scoped preset routing, APO health
  diagnostics, interactive endpoint binding, and gapless level-matched A/B testing.
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)]
  [string]$Command = "status",

  [Parameter(Position = 1)]
  [string]$Arg1 = "",

  [Parameter(Position = 2)]
  [string]$Arg2 = "",

  [switch]$All
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$script:ApoClsid = "{EACD2258-FCAC-4FF4-B36D-419E924A6D79}"
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$script:PresetCatalog = [ordered]@{
  "lcd2c" = @{
    label          = "Audeze LCD-2 Classic (Harman EQ)"
    eq_preset      = "lcd2c_stock.txt"
    flat_preset    = "lcd2c_flat_ab.txt"
    flat_label     = "Flat / Stock (-7.0 dB)"
    default_match  = "Schiit"
  }
  "d3v" = @{
    label          = "ADAM Audio D3V (Desk Room EQ)"
    eq_preset      = "adam_d3v.txt"
    flat_preset    = "adam_d3v_flat_ab.txt"
    flat_label     = "Flat / Uncorrected"
    default_match  = "D3V"
  }
  "pc360" = @{
    label          = "Sennheiser PC 360 G4ME (Harman EQ)"
    eq_preset      = "pc360_harman.txt"
    flat_preset    = "pc360_flat_ab.txt"
    flat_label     = "Flat / Stock (-9.0 dB)"
    default_match  = ""
  }
}

function Get-EqualizerApoPaths {
  $installPath = "C:\Program Files\EqualizerAPO"
  $configPath = Join-Path $installPath "config"

  $regKey = "HKLM:\SOFTWARE\EqualizerAPO"
  if (Test-Path $regKey) {
    $props = Get-ItemProperty -Path $regKey -ErrorAction SilentlyContinue
    if ($props -and $props.PSObject.Properties["InstallPath"] -and $props.InstallPath) {
      $installPath = $props.InstallPath
    }
    if ($props -and $props.PSObject.Properties["ConfigPath"] -and $props.ConfigPath) {
      $configPath = $props.ConfigPath
    } else {
      $configPath = Join-Path $installPath "config"
    }
  }

  $profileRoot = Join-Path $configPath "eq-profiles"
  return [PSCustomObject]@{
    InstallPath  = $installPath
    ConfigPath   = $configPath
    MainConfig   = Join-Path $configPath "config.txt"
    ProfileRoot  = $profileRoot
    PresetsDir   = Join-Path $profileRoot "presets"
    BindingsFile = Join-Path $profileRoot "bindings.json"
    ActiveFile   = Join-Path $profileRoot "active.txt"
  }
}

function Get-DefaultRenderGuid {
  if (-not ("EqAudioEndpointHelper" -as [type])) {
    $csCode = @"
using System;
using System.Runtime.InteropServices;

public static class EqAudioEndpointHelper {
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
  private class MMDeviceEnumeratorCom {}

  [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  private interface IMMDeviceEnumerator {
    [PreserveSig] int EnumAudioEndpoints(int dataFlow, uint dwStateMask, out IntPtr ppDevices);
    [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppEndpoint);
  }

  [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
  private interface IMMDevice {
    [PreserveSig] int Activate(ref Guid iid, uint dwClsCtx, IntPtr pActivationParams, out IntPtr ppInterface);
    [PreserveSig] int OpenPropertyStore(uint stgmAccess, out IntPtr ppProperties);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string ppstrId);
  }

  public static string GetDefaultRenderGuid() {
    IMMDeviceEnumerator enumerator = null;
    IMMDevice device = null;
    try {
      enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorCom());
      int hr = enumerator.GetDefaultAudioEndpoint(0, 1, out device);
      if (hr != 0 || device == null) return null;
      string fullId;
      hr = device.GetId(out fullId);
      if (hr != 0 || string.IsNullOrEmpty(fullId)) return null;
      int idx = fullId.LastIndexOf("}.", StringComparison.Ordinal);
      return idx >= 0 ? fullId.Substring(idx + 2) : fullId;
    } catch {
      return null;
    } finally {
      if (device != null) Marshal.ReleaseComObject(device);
      if (enumerator != null) Marshal.ReleaseComObject(enumerator);
    }
  }
}
"@
    try {
      Add-Type -TypeDefinition $csCode -Language CSharp -ErrorAction Stop | Out-Null
    } catch {
      return $null
    }
  }

  try {
    return [EqAudioEndpointHelper]::GetDefaultRenderGuid()
  } catch {
    return $null
  }
}

function Get-RegValueSafe {
  param(
    [string]$Path,
    [string]$Name
  )
  if (-not (Test-Path -LiteralPath $Path)) { return $null }
  try {
    $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    $prop = $item.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
  } catch {
    return $null
  }
}

function Get-PlaybackEndpoints {
  param([switch]$IncludeInactive)

  $renderRoot = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render"
  if (-not (Test-Path -LiteralPath $renderRoot)) { return @() }

  $defaultGuid = Get-DefaultRenderGuid
  $endpoints = @()

  foreach ($key in (Get-ChildItem -LiteralPath $renderRoot -ErrorAction SilentlyContinue)) {
    $guid = $key.PSChildName
    $state = Get-RegValueSafe -Path $key.PSPath -Name "DeviceState"
    if ($null -eq $state) { continue }
    $stateInt = [int]$state
    if (-not $IncludeInactive -and $stateInt -ne 1) { continue }

    $propsPath = Join-Path $key.PSPath "Properties"
    $fxPath = Join-Path $key.PSPath "FxProperties"

    $connName = [string](Get-RegValueSafe -Path $propsPath -Name "{a45c254e-df1c-4efd-8020-67d146a850e0},2")
    $devName  = [string](Get-RegValueSafe -Path $propsPath -Name "{b3f8fa53-0004-438e-9003-51a46e139bfc},6")
    $friendly = [string](Get-RegValueSafe -Path $propsPath -Name "{a45c254e-df1c-4efd-8020-67d146a850e0},14")

    if ([string]::IsNullOrWhiteSpace($connName) -and [string]::IsNullOrWhiteSpace($devName)) { continue }
    if ([string]::IsNullOrWhiteSpace($friendly)) {
      $friendly = "$connName ($devName)".Trim()
    }

    $apoInstalled = $false
    $sysFxDisabled = $false
    if (Test-Path -LiteralPath $fxPath) {
      $fxItem = Get-Item -LiteralPath $fxPath -ErrorAction SilentlyContinue
      if ($fxItem) {
        foreach ($valName in $fxItem.GetValueNames()) {
          $rawVal = $fxItem.GetValue($valName)
          if ($valName -eq "{1da5d803-d492-4edd-8c23-e0c0ffee7f0e},5") {
            try {
              if ([int]$rawVal -eq 1) { $sysFxDisabled = $true }
            } catch {}
          }
          if ($rawVal -is [string]) {
            if ($rawVal.IndexOf($script:ApoClsid, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
              $apoInstalled = $true
            }
          } elseif ($rawVal -is [string[]]) {
            foreach ($entry in $rawVal) {
              if ($entry -and $entry.IndexOf($script:ApoClsid, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $apoInstalled = $true
              }
            }
          }
        }
      }
    }

    $stateLabel = switch ($stateInt) {
      1 { "Active" }
      2 { "Disabled" }
      4 { "NotPresent" }
      8 { "Unplugged" }
      default { "State($stateInt)" }
    }

    $isDefault = $false
    if ($defaultGuid -and $guid.Equals($defaultGuid, [System.StringComparison]::OrdinalIgnoreCase)) {
      $isDefault = $true
    }

    $endpoints += [PSCustomObject]@{
      Guid             = $guid
      DeviceName       = $devName.Trim()
      ConnectionName   = $connName.Trim()
      FriendlyName     = $friendly.Trim()
      ApoNoGuidString  = ("$($devName.Trim()) $($connName.Trim())").Trim()
      ApoFullString    = ("$($devName.Trim()) $($connName.Trim()) $guid").Trim()
      State            = $stateInt
      StateLabel       = $stateLabel
      IsDefault        = $isDefault
      ApoInstalled     = $apoInstalled
      SysFxDisabled    = $sysFxDisabled
    }
  }

  if ($endpoints.Count -eq 0) { return @() }
  return @($endpoints | Sort-Object -Property @{Expression = { -not $_.IsDefault }}, @{Expression = { $_.State }}, @{Expression = { $_.FriendlyName }})
}

function Test-ApoDeviceMatch {
  param(
    [Parameter(Mandatory = $true)]$Endpoint,
    [Parameter(Mandatory = $true)][string]$Pattern
  )

  # Mirrors Equalizer APO DeviceFilterFactory::matchDevice semantics:
  # ';' separates OR alternatives; whitespace separates AND substrings.
  $alternatives = $Pattern.Split(';')
  foreach ($alt in $alternatives) {
    $trimmed = $alt.Trim()
    if ([string]::IsNullOrEmpty($trimmed)) { continue }
    $words = @($trimmed -split '\s+' | Where-Object { $_ -ne "" })
    if ($words.Count -eq 0) { continue }
    if ($words.Count -eq 1 -and $words[0].Equals("all", [System.StringComparison]::OrdinalIgnoreCase)) {
      return $true
    }

    $allMatch = $true
    foreach ($word in $words) {
      $haystack = if ($word.Contains('{')) { $Endpoint.ApoFullString } else { $Endpoint.ApoNoGuidString }
      if ($haystack.IndexOf($word, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) {
        $allMatch = $false
        break
      }
    }
    if ($allMatch) { return $true }
  }
  return $false
}

function Read-Bindings {
  param($Paths)

  if (-not (Test-Path $Paths.BindingsFile)) {
    return [PSCustomObject]@{
      machine  = "custom"
      bindings = @()
    }
  }

  $raw = [System.IO.File]::ReadAllText($Paths.BindingsFile, $script:Utf8NoBom)
  if ([string]::IsNullOrWhiteSpace($raw)) {
    return [PSCustomObject]@{
      machine  = "custom"
      bindings = @()
    }
  }

  $parsed = $raw | ConvertFrom-Json
  $list = @()
  if ($parsed.PSObject.Properties["bindings"] -and $null -ne $parsed.bindings) {
    $list = @($parsed.bindings)
  }

  $machine = "custom"
  if ($parsed.PSObject.Properties["machine"] -and $parsed.machine) {
    $machine = [string]$parsed.machine
  }

  return [PSCustomObject]@{
    machine  = $machine
    bindings = $list
  }
}

function Write-TextAtomic {
  param(
    [string]$Path,
    [string]$Content
  )
  try {
    [System.IO.File]::WriteAllText($Path, $Content, $script:Utf8NoBom)
  } catch [System.UnauthorizedAccessException] {
    Write-Error "Permission denied writing '$Path'. Re-run windows\install.ps1 as Administrator to grant your user write access to eq-profiles\."
    exit 1
  }
}

function Save-BindingsAndApply {
  param(
    $Paths,
    $Config
  )

  if (-not (Test-Path $Paths.ProfileRoot)) {
    Write-Error "Profile directory not found: $($Paths.ProfileRoot). Run windows\install.ps1 first."
    exit 1
  }

  $json = $Config | ConvertTo-Json -Depth 5
  Write-TextAtomic -Path $Paths.BindingsFile -Content ($json + "`r`n")

  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add("# Auto-generated by eq-ctl.ps1 - do not edit manually.")
  $lines.Add("# Equalizer APO watches ConfigPath and reloads this file instantaneously on save.")
  $lines.Add("")

  foreach ($b in @($Config.bindings)) {
    if ([string]::IsNullOrWhiteSpace($b.device_pattern)) { continue }
    $mode = if ($b.mode) { [string]$b.mode } else { "eq" }
    $lines.Add("# Profile: $($b.key) | $($b.label) | Mode: $mode")

    if ($mode -eq "eq") {
      $lines.Add("Device: $($b.device_pattern)")
      $lines.Add("Include: presets\$($b.eq_preset)")
    } elseif ($mode -eq "flat") {
      $lines.Add("Device: $($b.device_pattern)")
      $lines.Add("Include: presets\$($b.flat_preset)")
    } else {
      $lines.Add("# Device: $($b.device_pattern) (RAW 0 dB bypass)")
    }
    $lines.Add("")
  }

  $content = ($lines -join "`r`n")
  Write-TextAtomic -Path $Paths.ActiveFile -Content $content
}

function Resolve-TargetBinding {
  param(
    $Config,
    $Endpoints,
    [string]$RequestedKey
  )

  $bindings = @($Config.bindings)
  if ($bindings.Count -eq 0) {
    Write-Host "No audio devices are bound yet. Run 'eq-bind' to bind a device." -ForegroundColor Yellow
    return $null
  }

  if (-not [string]::IsNullOrWhiteSpace($RequestedKey)) {
    $match = $bindings | Where-Object { $_.key -ieq $RequestedKey } | Select-Object -First 1
    if ($null -eq $match) {
      Write-Host "Unknown or unbound profile '$RequestedKey'. Bound profiles: $((($bindings | ForEach-Object { $_.key }) -join ', '))" -ForegroundColor Red
      return $null
    }
    return $match
  }

  $defaultEp = $Endpoints | Where-Object { $_.IsDefault } | Select-Object -First 1
  if ($defaultEp) {
    foreach ($b in $bindings) {
      if (Test-ApoDeviceMatch -Endpoint $defaultEp -Pattern $b.device_pattern) {
        return $b
      }
    }
    Write-Host "Current Windows default output '$($defaultEp.FriendlyName)' is not bound to any EQ profile." -ForegroundColor Yellow
    Write-Host "Bound profiles: $((($bindings | ForEach-Object { "$($_.key) [$($_.device_pattern)]" }) -join ', '))"
    Write-Host "Tip: pass a profile name explicitly (e.g., 'eq-compare lcd2c') or run 'eq-bind'."
    return $null
  }

  if ($bindings.Count -eq 1) {
    return $bindings[0]
  }

  Write-Host "Could not detect default output; specify a profile: $((($bindings | ForEach-Object { $_.key }) -join ', '))" -ForegroundColor Yellow
  return $null
}

function Show-EndpointHealthWarning {
  param(
    $Binding,
    $Endpoints
  )
  $matched = @($Endpoints | Where-Object { Test-ApoDeviceMatch -Endpoint $_ -Pattern $Binding.device_pattern })
  if ($matched.Count -eq 0) {
    Write-Host "  [!] Device matching '$($Binding.device_pattern)' is not currently active/connected." -ForegroundColor Yellow
    return
  }
  foreach ($ep in $matched) {
    if (-not $ep.ApoInstalled) {
      Write-Host "  [!] WARNING: Equalizer APO is NOT installed on '$($ep.FriendlyName)'!" -ForegroundColor Red
      Write-Host "      Run 'eq-selector', tick '$($ep.FriendlyName)', and reboot (or restart Windows Audio)." -ForegroundColor Yellow
    }
    if ($ep.SysFxDisabled) {
      Write-Host "  [!] WARNING: Windows 'Audio enhancements' is OFF on '$($ep.FriendlyName)'!" -ForegroundColor Red
      Write-Host "      Enable 'Device Default Effects' in Settings -> System -> Sound -> $($ep.FriendlyName)." -ForegroundColor Yellow
    }
  }
}

function Format-ModeBanner {
  param($Binding)
  switch ($Binding.mode) {
    "eq"   { return "EQ ACTIVE  -> $($Binding.label) ($($Binding.eq_preset))" }
    "flat" { return "FLAT A/B   -> $($Binding.flat_label) ($($Binding.flat_preset))" }
    "raw"  { return "RAW BYPASS -> 0.0 dB passthrough (no EQ, no preamp)" }
    default { return "$($Binding.mode)" }
  }
}

function Show-Devices {
  param(
    $Config,
    [switch]$IncludeInactive
  )

  $endpoints = Get-PlaybackEndpoints -IncludeInactive:$IncludeInactive
  if ($endpoints.Count -eq 0) {
    Write-Host "No playback endpoints found in Windows registry." -ForegroundColor Yellow
    return
  }

  $i = 1
  foreach ($ep in $endpoints) {
    $defMark = if ($ep.IsDefault) { "*" } else { " " }
    $apoText = if ($ep.ApoInstalled) { "APO:YES" } else { "APO:NO " }
    $fxText  = if ($ep.SysFxDisabled) { "SysFx:OFF!" } else { "SysFx:ON  " }

    $matchedProfiles = @()
    foreach ($b in @($Config.bindings)) {
      if (Test-ApoDeviceMatch -Endpoint $ep -Pattern $b.device_pattern) {
        $matchedProfiles += "$($b.key)($($b.mode))"
      }
    }
    $bindText = if ($matchedProfiles.Count -gt 0) { "Bound: " + ($matchedProfiles -join ", ") } else { "Unbound" }

    $line = " {0} [{1,2}] {2,-42} | {3,-10} | {4} | {5} | {6}" -f $defMark, $i, $ep.FriendlyName, $ep.StateLabel, $apoText, $fxText, $bindText
    if ($ep.IsDefault) {
      Write-Host $line -ForegroundColor Cyan
    } elseif ($ep.SysFxDisabled -and $ep.ApoInstalled) {
      Write-Host $line -ForegroundColor Yellow
    } else {
      Write-Host $line
    }
    $i++
  }
  Write-Host ""
  Write-Host " (* = Current Windows Default Output; use 'eq-devices -All' to include unplugged devices)" -ForegroundColor DarkGray
}

function Show-Status {
  param($Paths, $Config)

  $endpoints = Get-PlaybackEndpoints
  $defaultEp = $endpoints | Where-Object { $_.IsDefault } | Select-Object -First 1

  $mainOk = $false
  if (Test-Path $Paths.MainConfig) {
    $mainText = [System.IO.File]::ReadAllText($Paths.MainConfig, $script:Utf8NoBom)
    if ($mainText -match '(?im)^\s*Include:\s*eq-profiles\\active\.txt\s*$') {
      $mainOk = $true
    }
  }

  Write-Host "Equalizer APO : $($Paths.InstallPath)"
  Write-Host "Config Router : $(if ($mainOk) { 'OK (config.txt -> eq-profiles\active.txt)' } else { 'NOT LINKED - run windows\install.ps1' })"
  Write-Host "Machine Role  : $($Config.machine)"

  if ($defaultEp) {
    $apoState = if ($defaultEp.ApoInstalled) { "installed" } else { "NOT INSTALLED (run 'eq-selector')" }
    $fxState  = if ($defaultEp.SysFxDisabled) { "DISABLED (enable 'Device Default Effects'!)" } else { "enabled" }
    Write-Host "Default Output: $($defaultEp.FriendlyName)"
    Write-Host "  APO Pattern : $($defaultEp.ApoNoGuidString)"
    Write-Host "  APO Hook    : $apoState"
    Write-Host "  Audio Fx    : $fxState"

    $activeBinding = $null
    foreach ($b in @($Config.bindings)) {
      if (Test-ApoDeviceMatch -Endpoint $defaultEp -Pattern $b.device_pattern) {
        $activeBinding = $b
        break
      }
    }
    if ($activeBinding) {
      Write-Host "  Active EQ   : $(Format-ModeBanner -Binding $activeBinding)" -ForegroundColor Green
    } else {
      Write-Host "  Active EQ   : UNMANAGED (transparent passthrough)" -ForegroundColor DarkGray
    }
  } else {
    Write-Host "Default Output: (could not query default playback endpoint)" -ForegroundColor Yellow
  }

  Write-Host ""
  Write-Host "Bound Profiles:"
  if (@($Config.bindings).Count -eq 0) {
    Write-Host "  (none - run 'eq-bind' to attach a preset to a device)" -ForegroundColor Yellow
  } else {
    foreach ($b in @($Config.bindings)) {
      $connected = @($endpoints | Where-Object { Test-ApoDeviceMatch -Endpoint $_ -Pattern $b.device_pattern })
      $connTag = if ($connected.Count -gt 0) {
        $ep0 = $connected[0]
        if (-not $ep0.ApoInstalled) { "connected, APO MISSING!" }
        elseif ($ep0.SysFxDisabled) { "connected, Audio Fx OFF!" }
        else { "connected, APO OK" }
      } else {
        "not connected"
      }
      Write-Host ("  - {0,-6} [{1,-4}] pattern='{2}' ({3}) -> {4}" -f $b.key, $b.mode.ToUpper(), $b.device_pattern, $connTag, $b.label)
    }
  }
}

function Invoke-Bind {
  param(
    $Paths,
    $Config,
    [string]$ProfileKey,
    [string]$PatternArg
  )

  if ([string]::IsNullOrWhiteSpace($ProfileKey)) {
    Write-Host "Available profiles:"
    foreach ($k in $script:PresetCatalog.Keys) {
      Write-Host ("  {0,-6} - {1}" -f $k, $script:PresetCatalog[$k].label)
    }
    $ProfileKey = (Read-Host "Profile to bind (lcd2c / d3v / pc360)").Trim().ToLowerInvariant()
  } else {
    $ProfileKey = $ProfileKey.Trim().ToLowerInvariant()
  }

  if (-not $script:PresetCatalog.Contains($ProfileKey)) {
    Write-Host "Unknown profile '$ProfileKey'. Supported: $($script:PresetCatalog.Keys -join ', ')" -ForegroundColor Red
    exit 1
  }

  $meta = $script:PresetCatalog[$ProfileKey]
  $pattern = $PatternArg.Trim()

  if ([string]::IsNullOrWhiteSpace($pattern)) {
    $endpoints = @(Get-PlaybackEndpoints)
    Write-Host ""
    Write-Host "Active Windows playback endpoints:"
    Show-Devices -Config $Config
    if ($endpoints.Count -gt 0) {
      Write-Host "Enter endpoint number [1-$($endpoints.Count)], or type a custom APO Device pattern"
    } else {
      Write-Host "Type a custom APO Device pattern (no active endpoints detected)"
    }
    if ($meta.default_match) {
      Write-Host "(Press Enter to use default pattern '$($meta.default_match)'): " -NoNewline
    } else {
      Write-Host "(e.g. 'Realtek Headphones'): " -NoNewline
    }
    $choice = (Read-Host).Trim()

    if ([string]::IsNullOrWhiteSpace($choice)) {
      if ($meta.default_match) {
        $pattern = $meta.default_match
      } else {
        Write-Host "Cancelled: no device pattern provided." -ForegroundColor Yellow
        return
      }
    } elseif ($choice -match '^\d+$') {
      $idx = [int]$choice
      if ($idx -lt 1 -or $idx -gt $endpoints.Count) {
        Write-Host "Invalid selection '$choice'." -ForegroundColor Red
        exit 1
      }
      $pattern = $endpoints[$idx - 1].ApoNoGuidString
    } else {
      $pattern = $choice
    }
  }

  $updated = @()
  $found = $false
  foreach ($b in @($Config.bindings)) {
    if ($b.key -ieq $ProfileKey) {
      $b.device_pattern = $pattern
      $b.label          = $meta.label
      $b.eq_preset      = $meta.eq_preset
      $b.flat_preset    = $meta.flat_preset
      $b.flat_label     = $meta.flat_label
      $found = $true
    }
    $updated += $b
  }

  if (-not $found) {
    $updated += [PSCustomObject]@{
      key            = $ProfileKey
      label          = $meta.label
      device_pattern = $pattern
      eq_preset      = $meta.eq_preset
      flat_preset    = $meta.flat_preset
      flat_label     = $meta.flat_label
      mode           = "eq"
    }
  }

  $Config.bindings = $updated
  Save-BindingsAndApply -Paths $Paths -Config $Config
  Write-Host "Bound '$ProfileKey' -> Device: $pattern" -ForegroundColor Green

  $endpoints = Get-PlaybackEndpoints
  $boundObj = $Config.bindings | Where-Object { $_.key -ieq $ProfileKey } | Select-Object -First 1
  if ($boundObj) {
    Show-EndpointHealthWarning -Binding $boundObj -Endpoints $endpoints
  }
}

function Invoke-Unbind {
  param($Paths, $Config, [string]$ProfileKey)

  if ([string]::IsNullOrWhiteSpace($ProfileKey)) {
    Write-Host "Usage: eq-ctl.ps1 unbind <lcd2c|d3v|pc360>" -ForegroundColor Yellow
    exit 1
  }

  $remaining = @($Config.bindings | Where-Object { $_.key -ine $ProfileKey })
  if ($remaining.Count -eq @($Config.bindings).Count) {
    Write-Host "Profile '$ProfileKey' was not bound." -ForegroundColor Yellow
    return
  }

  $Config.bindings = $remaining
  Save-BindingsAndApply -Paths $Paths -Config $Config
  Write-Host "Unbound '$ProfileKey'." -ForegroundColor Green
}

function Invoke-SetMode {
  param($Paths, $Config, [string]$Mode, [string]$ProfileKey)

  $endpoints = Get-PlaybackEndpoints
  $target = Resolve-TargetBinding -Config $Config -Endpoints $endpoints -RequestedKey $ProfileKey
  if ($null -eq $target) { exit 1 }

  $target.mode = $Mode
  Save-BindingsAndApply -Paths $Paths -Config $Config
  Write-Host "[$($target.key)] $(Format-ModeBanner -Binding $target)" -ForegroundColor Green
  Show-EndpointHealthWarning -Binding $target -Endpoints $endpoints
}

function Invoke-Toggle {
  param($Paths, $Config, [string]$ProfileKey)

  $endpoints = Get-PlaybackEndpoints
  $target = Resolve-TargetBinding -Config $Config -Endpoints $endpoints -RequestedKey $ProfileKey
  if ($null -eq $target) { exit 1 }

  $target.mode = if ($target.mode -eq "eq") { "flat" } else { "eq" }
  Save-BindingsAndApply -Paths $Paths -Config $Config
  $color = if ($target.mode -eq "eq") { "Green" } else { "Yellow" }
  Write-Host "[$($target.key)] $(Format-ModeBanner -Binding $target)" -ForegroundColor $color
  Show-EndpointHealthWarning -Binding $target -Endpoints $endpoints
}

function Invoke-Compare {
  param($Paths, $Config, [string]$ProfileKey)

  $endpoints = Get-PlaybackEndpoints
  $target = Resolve-TargetBinding -Config $Config -Endpoints $endpoints -RequestedKey $ProfileKey
  if ($null -eq $target) { exit 1 }

  Write-Host "Gapless Level-Matched A/B Compare [$($target.label)]" -ForegroundColor Cyan
  Write-Host "  [SPACE] Flip EQ <-> $($target.flat_label)"
  Write-Host "  [r]     Raw 0.0 dB bypass"
  Write-Host "  [q/Esc] Quit (restores EQ)"
  Show-EndpointHealthWarning -Binding $target -Endpoints $endpoints
  Write-Host ""

  $target.mode = "eq"
  Save-BindingsAndApply -Paths $Paths -Config $Config
  Write-Host "  $(Format-ModeBanner -Binding $target)" -ForegroundColor Green

  try {
    while ($true) {
      $keyInfo = [Console]::ReadKey($true)
      if ($keyInfo.Key -eq [ConsoleKey]::Q -or $keyInfo.Key -eq [ConsoleKey]::Escape) {
        break
      } elseif ($keyInfo.Key -eq [ConsoleKey]::R) {
        $target.mode = "raw"
        Save-BindingsAndApply -Paths $Paths -Config $Config
        Write-Host "  $(Format-ModeBanner -Binding $target)" -ForegroundColor DarkYellow
      } elseif ($keyInfo.Key -eq [ConsoleKey]::Spacebar -or $keyInfo.Key -eq [ConsoleKey]::Enter) {
        $target.mode = if ($target.mode -eq "eq") { "flat" } else { "eq" }
        Save-BindingsAndApply -Paths $Paths -Config $Config
        $color = if ($target.mode -eq "eq") { "Green" } else { "Yellow" }
        Write-Host "  $(Format-ModeBanner -Binding $target)" -ForegroundColor $color
      }
    }
  } finally {
    $target.mode = "eq"
    Save-BindingsAndApply -Paths $Paths -Config $Config
    Write-Host ""
    Write-Host "Restored: $(Format-ModeBanner -Binding $target)" -ForegroundColor Green
  }
}

function Invoke-Selector {
  param($Paths)

  $exe = Join-Path $Paths.InstallPath "DeviceSelector.exe"
  if (-not (Test-Path $exe)) {
    $exe = Join-Path $Paths.InstallPath "Configurator.exe"
  }
  if (-not (Test-Path $exe)) {
    Write-Host "Could not find DeviceSelector.exe or Configurator.exe in '$($Paths.InstallPath)'." -ForegroundColor Red
    exit 1
  }
  Write-Host "Launching $exe (elevated)..."
  Start-Process -FilePath $exe -Verb RunAs
}

# --- Entrypoint ---
$paths = Get-EqualizerApoPaths
$config = Read-Bindings -Paths $paths

switch ($Command.ToLowerInvariant()) {
  "status"   { Show-Status -Paths $paths -Config $config }
  "devices"  { Show-Devices -Config $config -IncludeInactive:$All }
  "bind"     { Invoke-Bind -Paths $paths -Config $config -ProfileKey $Arg1 -PatternArg $Arg2 }
  "unbind"   { Invoke-Unbind -Paths $paths -Config $config -ProfileKey $Arg1 }
  "toggle"   { Invoke-Toggle -Paths $paths -Config $config -ProfileKey $Arg1 }
  "ab"       { Invoke-Toggle -Paths $paths -Config $config -ProfileKey $Arg1 }
  "compare"  { Invoke-Compare -Paths $paths -Config $config -ProfileKey $Arg1 }
  "on"       { Invoke-SetMode -Paths $paths -Config $config -Mode "eq" -ProfileKey $Arg1 }
  "eq"       { Invoke-SetMode -Paths $paths -Config $config -Mode "eq" -ProfileKey $Arg1 }
  "off"      { Invoke-SetMode -Paths $paths -Config $config -Mode "flat" -ProfileKey $Arg1 }
  "flat"     { Invoke-SetMode -Paths $paths -Config $config -Mode "flat" -ProfileKey $Arg1 }
  "raw"      { Invoke-SetMode -Paths $paths -Config $config -Mode "raw" -ProfileKey $Arg1 }
  "apply"    { Save-BindingsAndApply -Paths $paths -Config $config }
  "selector" { Invoke-Selector -Paths $paths }
  default {
    Write-Host "Usage: eq-ctl.ps1 {status|devices [-All]|bind [profile] [pattern]|unbind <profile>|toggle [profile]|ab [profile]|compare [profile]|on [profile]|off [profile]|raw [profile]|apply|selector}" -ForegroundColor Yellow
    exit 1
  }
}
