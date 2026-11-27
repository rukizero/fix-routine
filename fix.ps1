# ============================================================
# FIX_ROUTINE_SCRIPT  (marker checked by fix.exe before running a downloaded copy)
#  fix.ps1 - routine fixes for DOL office PCs  (SOURCE - edit this file)
#  Launch: right-click fix.exe > Run as administrator
#  fix.exe downloads this file from GitHub each run (fallback: copy next to exe, then embedded)
# ============================================================
# BATDIR = folder of fix.exe (name kept for compatibility with built exe)
if (-not $env:BATDIR -and $PSScriptRoot) { $env:BATDIR = "$PSScriptRoot\" }
$__isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $__isAdmin) {
    Write-Host 'NOT ADMIN: right-click fix.exe > Run as administrator' -ForegroundColor Red
    Read-Host 'Press Enter to close' | Out-Null
    exit 1
}
$ErrorActionPreference = 'Continue'
$stamp   = Get-Date -Format 'yyyyMMdd_HHmmss'
$workDir = 'C:\ProgramData\fix_routine'
$bakDir  = Join-Path $workDir "backup\$stamp"
$logFile = Join-Path $workDir 'log.txt'
New-Item -ItemType Directory -Force -Path $bakDir | Out-Null

# machine identity: computer names can repeat, BIOS serial makes it unique
$serial = ''
try { $serial = [string](Get-CimInstance Win32_BIOS -ErrorAction Stop).SerialNumber } catch { }
$serial = ($serial -replace '[^A-Za-z0-9-]', '').Trim()
if (-not $serial -or $serial -match '^(0+|Default|ToBeFilledByOEM|SystemSerialNumber|None)$') {
    $serial = 'GUID' + ((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Cryptography' -ErrorAction SilentlyContinue).MachineGuid -replace '-', '').Substring(0, 8)
}
$pcId = "$($env:COMPUTERNAME)_$serial"

$issues = New-Object System.Collections.Generic.List[string]
function Write-Log([string]$msg) {
    $line = "[{0}] [{1}] {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $pcId, $msg
    if ($msg -match '\b(ERROR|WARN)\b|SKIP \(') { $issues.Add($line); Write-Host $line -ForegroundColor Yellow }
    else { Write-Host $line }
    Add-Content -LiteralPath $logFile -Value $line -Encoding UTF8
}

Write-Log "===== fix start ====="
try {
    $cs  = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $os  = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $ip  = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' } | ForEach-Object IPAddress) -join ','
    $mac = (Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up' | ForEach-Object MacAddress) -join ','
    $scriptSrc = if ($env:FIX_SOURCE) { $env:FIX_SOURCE } else { 'fix.ps1' }
    Write-Log "INFO script=$scriptSrc"
    Write-Log "INFO name=$($env:COMPUTERNAME) serial=$serial model=$($cs.Manufacturer) $($cs.Model) os=$($os.Caption) $($os.Version) user=$($cs.UserName) ip=$ip mac=$mac"
} catch { Write-Log "INFO WARN: could not read machine info: $($_.Exception.Message)" }

# FIX_ONLY=2 (env) runs only that fix; empty = run all
function Test-Fix([string]$n) { (-not $env:FIX_ONLY) -or ($env:FIX_ONLY -eq $n) }

# loaded real user hives (logged-on users), for per-user settings
$userHives = @(Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue |
    Where-Object { $_.PSChildName -match '^S-1-5-21-[\d-]+$' } |
    ForEach-Object { "Registry::HKEY_USERS\$($_.PSChildName)" })

function Set-Reg([string]$path, [string]$name, $value, [string]$type = 'DWord') {
    if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null }
    New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $type -Force | Out-Null
}

# ------------------------------------------------------------
# FIX 1: iLands shortcuts open in Google Chrome
#   Target = chrome.exe --source-shortcut-location=desktop -k <its own ilands URL>
#   Searches .lnk on all users' desktops (incl. Public, OneDrive) containing ilands.dol.go.th
#   (IE / Edge / Chrome, "- Copy" too). Only https://ilands.dol.go.th; train-ilands left alone.
# ------------------------------------------------------------
if (Test-Fix 1) {
try {
    $sh = New-Object -ComObject WScript.Shell
    if ($env:FIX_TESTDIR) {
        $lnks = Get-ChildItem -Path (Join-Path $env:FIX_TESTDIR '*.lnk') -ErrorAction SilentlyContinue
    } else {
        $paths = @('C:\Users\Public\Desktop\*.lnk')
        foreach ($u in Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue) {
            $paths += (Join-Path $u.FullName 'Desktop\*.lnk')
            $paths += (Join-Path $u.FullName 'OneDrive*\*\*.lnk')
        }
        $lnks = Get-ChildItem -Path $paths -ErrorAction SilentlyContinue
    }

    $FIX1_PREFIX = '--source-shortcut-location=desktop -k '
    $chrome = @("$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
                "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe") +
              @(Get-ChildItem 'C:\Users\*\AppData\Local\Google\Chrome\Application\chrome.exe' -ErrorAction SilentlyContinue | ForEach-Object FullName) |
              Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

    $items = @()
    foreach ($f in $lnks) {
        $l = $sh.CreateShortcut($f.FullName)
        if (("$($l.TargetPath) $($l.Arguments)") -match 'ilands\.dol\.go\.th') { $items += ,@($f, $l) }
    }
    if (-not $items.Count) { Write-Log "FIX1 WARN: no iLands shortcut found" }

    $n = 0
    # step 1: undo v1 bug (27 Nov 2026) that turned "iexplore.exe -k URL" into "-k =desktop -k URL"
    foreach ($it in $items) {
        $f = $it[0]; $l = $it[1]
        if ($l.TargetPath -match 'iexplore\.exe$' -and $l.Arguments -match '-k =desktop -k ') {
            $n++; Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $bakDir ("{0}_{1}" -f $n, $f.Name)) -Force
            $before = $l.Arguments
            $l.Arguments = $before.Replace('-k =desktop -k ', '-k ')
            $l.Save()
            Write-Log "FIX1 REPAIRED (undo old bug): $($f.FullName)"
            Write-Log "    before: $($l.TargetPath) $before"
            Write-Log "    after : $($l.TargetPath) $($l.Arguments)"
        }
    }

    # step 2: every main iLands shortcut (https://ilands.dol.go.th, not train-) -> Chrome
    if (-not $chrome -and $items.Count) { Write-Log "FIX1 WARN: Google Chrome not installed, shortcuts not changed" }
    foreach ($it in $items) {
        $f = $it[0]; $l = $it[1]
        $m = [regex]::Match("$($l.TargetPath) $($l.Arguments)", 'https?://ilands\.dol\.go\.th[^\s"]*')
        if (-not $m.Success) {
            Write-Log "FIX1 not touched (not main iLands): $($f.Name) | $($l.TargetPath) $($l.Arguments)"
            continue
        }
        if (-not $chrome) { continue }
        $wantArgs = $FIX1_PREFIX + $m.Value
        if ($l.TargetPath -ieq $chrome -and $l.Arguments -eq $wantArgs) {
            Write-Log "FIX1 OK already : $($f.FullName)"
            continue
        }
        $n++; Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $bakDir ("{0}_{1}" -f $n, $f.Name)) -Force
        $before = "$($l.TargetPath) $($l.Arguments)"
        $icon = $l.IconLocation
        $l.TargetPath = $chrome
        $l.Arguments  = $wantArgs
        if ($icon -and $icon -notmatch '^,') { $l.IconLocation = $icon }
        $l.Save()
        Write-Log "FIX1 CHANGED   : $($f.FullName)"
        Write-Log "    before: $before"
        Write-Log "    after : $($l.TargetPath) $($l.Arguments)"
    }
} catch {
    Write-Log "FIX1 ERROR: $($_.Exception.Message)"
}
}

# ------------------------------------------------------------
# FIX 2: Chrome extensions off (Adobe Acrobat, McAfee WebAdvisor, HP Wolf Security)
#   - Adds them to Chrome policy ExtensionInstallBlocklist (HKLM)
#   - HP Wolf is force-installed by policy, so its entry in
#     ExtensionInstallForcelist is removed (forcelist beats blocklist)
#   - HP Wolf ID is detected by name from users' Chrome profiles
# ------------------------------------------------------------
if ($env:FIX_TESTDIR) { Write-Log "FIX2 skipped in test mode" } elseif (Test-Fix 2) {
try {
    $chromePol = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    $targets = @{
        'efaidnbmnnnibpcajpcglclefindmkaj' = 'Adobe Acrobat'
        'fheoggkfdfchfphceeifdbepaooicaho' = 'McAfee WebAdvisor'
        'gpmlagmcbcnjhkdjiofoenkfbaclgjkk' = 'HP Wolf Security Extension'
    }

    # find HP Wolf extension ID(s) by name in every user's Chrome profiles
    $mans = Get-ChildItem -Path 'C:\Users\*\AppData\Local\Google\Chrome\User Data\*\Extensions\*\*\manifest.json' -ErrorAction SilentlyContinue
    $seen = @{}
    foreach ($m in $mans) {
        try {
            $j = Get-Content -LiteralPath $m.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            $name = [string]$j.name
            if ($name -match '^__MSG_(.+)__$') {
                $key = $Matches[1]
                $loc = if ($j.default_locale) { $j.default_locale } else { 'en' }
                $mf  = Join-Path $m.DirectoryName "_locales\$loc\messages.json"
                if (Test-Path -LiteralPath $mf) {
                    $msgs = Get-Content -LiteralPath $mf -Raw -Encoding UTF8 | ConvertFrom-Json
                    $p = $msgs.PSObject.Properties | Where-Object { $_.Name -ieq $key } | Select-Object -First 1
                    if ($p) { $name = [string]$p.Value.message }
                }
            }
            $id = $m.Directory.Parent.Name
            $seen[$id] = $name
            if ($name -match 'Wolf|Sure Click|Bromium') { $targets[$id] = "HP Wolf ($name)" }
        } catch { }
    }

    # backup Chrome policy key before touching it
    if (Test-Path $chromePol) {
        reg export 'HKLM\SOFTWARE\Policies\Google\Chrome' (Join-Path $bakDir 'chrome_policy_HKLM.reg') /y | Out-Null
    }

    # remove target IDs (or HP-looking entries) from force-install lists
    $forceKeys = @("$chromePol\ExtensionInstallForcelist")
    $forceKeys += (Get-ChildItem 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue | ForEach-Object {
        "Registry::HKEY_USERS\$($_.PSChildName)\Software\Policies\Google\Chrome\ExtensionInstallForcelist" })
    foreach ($fk in $forceKeys) {
        if (-not (Test-Path $fk)) { continue }
        $props = (Get-ItemProperty -Path $fk).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }
        foreach ($p in $props) {
            $val = [string]$p.Value
            $id  = ($val -split ';')[0].Trim()
            if ($targets.ContainsKey($id) -or $val -match 'hp\.com|bromium|wolf') {
                if (-not $targets.ContainsKey($id)) { $targets[$id] = "HP Wolf (from forcelist: $val)" }
                Remove-ItemProperty -Path $fk -Name $p.Name -Force
                Write-Log "FIX2 removed from forcelist: $fk [$($p.Name)] = $val"
            }
        }
    }

    if (-not ($targets.Values | Where-Object { $_ -like 'HP Wolf*' })) {
        Write-Log "FIX2 WARN: HP Wolf extension ID not found. Extensions seen on this PC:"
        foreach ($k in $seen.Keys) { Write-Log "    $k = $($seen[$k])" }
    }

    # add to blocklist
    $bk = "$chromePol\ExtensionInstallBlocklist"
    if (-not (Test-Path $bk)) { New-Item -Path $bk -Force | Out-Null }
    $existing = (Get-ItemProperty -Path $bk).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }
    $have = @($existing | ForEach-Object { [string]$_.Value })
    $nums = @($existing | ForEach-Object { [int]0 + ($_.Name -as [int]) })
    $next = if ($nums.Count) { ($nums | Measure-Object -Maximum).Maximum + 1 } else { 1 }
    foreach ($id in $targets.Keys) {
        if ($have -contains $id) { Write-Log "FIX2 OK already blocked: $id ($($targets[$id]))"; continue }
        New-ItemProperty -Path $bk -Name "$next" -Value $id -PropertyType String -Force | Out-Null
        Write-Log "FIX2 BLOCKED: $id ($($targets[$id])) as value $next"
        $next++
    }
    Write-Log "FIX2 note: Chrome applies policy within ~1 min, or restart Chrome / open chrome://policy -> Reload"
} catch {
    Write-Log "FIX2 ERROR: $($_.Exception.Message)"
}
}

# ------------------------------------------------------------
# FIX 3: speed up
#   3a animation effects off (Settings > Accessibility > Visual effects)
#   3b Xbox / Game Bar / Game DVR off (+ Xbox services disabled)
#   3c clear temp files older than 1 day (all users + Windows\Temp)
# ------------------------------------------------------------
if (Test-Fix 3) {
# 3a ---------------------------------------------------------
try {
    Add-Type -Namespace FixRoutine -Name User32 -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, System.IntPtr pvParam, uint fWinIni);
'@ -ErrorAction SilentlyContinue
    # SPI_SETCLIENTAREAANIMATION = 0x1043 -> off, write to profile + broadcast (current user, live)
    [void][FixRoutine.User32]::SystemParametersInfo(0x1043, 0, [IntPtr]::Zero, 3)

    # Performance Options > Visual Effects = Custom:
    #   ON : Show thumbnails, translucent selection rectangle, smooth font edges, icon label shadows
    #   OFF: everything else
    foreach ($h in $userHives) {
        $desk = "$h\Control Panel\Desktop"
        $adv  = "$h\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
        Set-Reg "$h\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects" 'VisualFXSetting' 3
        Set-Reg "$desk\WindowMetrics" 'MinAnimate' '0' 'String'      # animate min/max
        Set-Reg $adv 'TaskbarAnimations' 0                            # taskbar animations
        Set-Reg "$h\Software\Microsoft\Windows\DWM" 'EnableAeroPeek' 0              # Peek
        Set-Reg "$h\Software\Microsoft\Windows\DWM" 'AlwaysHibernateThumbnails' 0   # save taskbar thumbnails
        Set-Reg $desk 'DragFullWindows' '0' 'String'                 # window contents while dragging
        Set-Reg $desk 'FontSmoothing' '2' 'String'                   # ON smooth font edges
        Set-Reg $adv 'IconsOnly' 0                                    # ON thumbnails instead of icons
        Set-Reg $adv 'ListviewAlphaSelect' 1                          # ON translucent selection
        Set-Reg $adv 'ListviewShadow' 1                               # ON icon label shadows
        # UserPreferencesMask: clear only the animation/fade/shadow bits, keep the rest
        $mask = (Get-ItemProperty -Path $desk -Name 'UserPreferencesMask' -ErrorAction SilentlyContinue).UserPreferencesMask
        if (-not $mask -or $mask.Length -lt 5) { $mask = [byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00) }
        $mask = [byte[]]$mask.Clone()
        $mask[0] = $mask[0] -band (-bnot 0x0E)  # menu anim, combo slide, listbox smooth scroll
        $mask[1] = $mask[1] -band (-bnot 0x2C)  # fade menu items, tooltip anim, cursor shadow
        $mask[2] = $mask[2] -band (-bnot 0x04)  # window shadows
        $mask[4] = $mask[4] -band (-bnot 0x02)  # animate controls inside windows
        Set-Reg $desk 'UserPreferencesMask' $mask 'Binary'
    }
    Write-Log "FIX3a visual effects = Custom (4 kept on) for $($userHives.Count) user hive(s); full effect after sign-out/restart"
} catch { Write-Log "FIX3a ERROR: $($_.Exception.Message)" }

# 3b ---------------------------------------------------------
try {
    foreach ($h in $userHives) {
        Set-Reg "$h\Software\Microsoft\Windows\CurrentVersion\GameDVR" 'AppCaptureEnabled' 0
        Set-Reg "$h\System\GameConfigStore" 'GameDVR_Enabled' 0
        Set-Reg "$h\Software\Microsoft\GameBar" 'UseNexusForGameBarEnabled' 0
        Set-Reg "$h\Software\Microsoft\GameBar" 'ShowStartupPanel' 0
        Set-Reg "$h\Software\Microsoft\GameBar" 'AutoGameModeEnabled' 0
    }
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR' 'AllowGameDVR' 0
    Write-Log "FIX3b Game Bar / Game DVR / Game Mode off"

    foreach ($svc in 'XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc') {
        $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
        if (-not $s) { Write-Log "FIX3b service $svc not present"; continue }
        if ($s.Status -ne 'Stopped') { Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue }
        Set-Service -Name $svc -StartupType Disabled -ErrorAction Stop
        Write-Log "FIX3b service $svc disabled"
    }
} catch { Write-Log "FIX3b ERROR: $($_.Exception.Message)" }

# 3c ---------------------------------------------------------
try {
    $cutoff = (Get-Date).AddDays(-1)
    $tempDirs = @('C:\Windows\Temp') + @(Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Join-Path $_.FullName 'AppData\Local\Temp' } | Where-Object { Test-Path -LiteralPath $_ })
    $freed = 0; $failed = 0
    foreach ($d in $tempDirs) {
        Get-ChildItem -LiteralPath $d -Recurse -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } | ForEach-Object {
                $len = $_.Length
                try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop; $freed += $len } catch { $failed++ }
            }
        # remove now-empty folders, deepest first
        Get-ChildItem -LiteralPath $d -Recurse -Directory -Force -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending | ForEach-Object {
                if (-not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue)) {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
    }
    Write-Log ("FIX3c temp cleared: {0:N1} MB freed, {1} file(s) in use skipped, {2} folder(s)" -f ($freed/1MB), $failed, $tempDirs.Count)
} catch { Write-Log "FIX3c ERROR: $($_.Exception.Message)" }
}

# ------------------------------------------------------------
# FIX 4: startup / power / Windows suggestions
#   4a OneDrive startup off (same as Task Manager > Startup > Disable)
#      + write full startup list to log so items can be reviewed one by one
#   4b power plan -> High performance
#   4c Windows tips / suggested apps / Start recommendations off
#   FIX_SKIP=4a (env) skips the OneDrive change but still lists startup
# ------------------------------------------------------------
if (Test-Fix 4) {
function Get-UserLabel([string]$hive) {
    $sid = Split-Path $hive -Leaf
    try { (New-Object System.Security.Principal.SecurityIdentifier $sid).Translate([System.Security.Principal.NTAccount]).Value } catch { $sid }
}
function Get-StartupState([string]$approvedKey, [string]$name) {
    $v = (Get-ItemProperty -Path $approvedKey -Name $name -ErrorAction SilentlyContinue).$name
    if ($v -and ($v[0] -band 1)) { 'DISABLED' } else { 'enabled ' }
}

# 4a ---------------------------------------------------------
try {
    $disabledBin = [byte[]](3,0,0,0,0,0,0,0,0,0,0,0)
    foreach ($h in $userHives) {
        $run  = "$h\Software\Microsoft\Windows\CurrentVersion\Run"
        $appr = "$h\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"
        if (-not (Test-Path $run)) { continue }
        foreach ($p in ((Get-ItemProperty $run).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' })) {
            if ($p.Name -like 'OneDrive*' -or [string]$p.Value -match 'OneDrive\.exe') {
                if ($env:FIX_SKIP -match '4a') { Write-Log "FIX4a (skipped) OneDrive startup found: $(Get-UserLabel $h) [$($p.Name)]"; continue }
                Set-Reg $appr $p.Name $disabledBin 'Binary'
                Write-Log "FIX4a OneDrive startup disabled: $(Get-UserLabel $h) [$($p.Name)]"
            }
        }
    }

    # startup inventory
    $cv = 'Software\Microsoft\Windows\CurrentVersion'
    $src = @()
    foreach ($h in $userHives) {
        $src += ,@((Get-UserLabel $h), "$h\$cv\Run", "$h\$cv\Explorer\StartupApproved\Run")
    }
    $src += ,@('ALL USERS', "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run")
    $src += ,@('ALL USERS (32bit)', "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run", "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run32")
    Write-Log "FIX4a ---- startup list (review, tell which to disable) ----"
    foreach ($s in $src) {
        if (-not (Test-Path $s[1])) { continue }
        foreach ($p in ((Get-ItemProperty $s[1]).PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' })) {
            Write-Log ("  STARTUP {0} | {1} | {2} | {3}" -f (Get-StartupState $s[2] $p.Name), $s[0], $p.Name, $p.Value)
        }
    }
    $folders = @(@('ALL USERS', 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'))
    foreach ($h in $userHives) {
        $prof = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$(Split-Path $h -Leaf)" -ErrorAction SilentlyContinue).ProfileImagePath
        if ($prof) { $folders += ,@((Get-UserLabel $h), "$prof\AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup", "$h\$cv\Explorer\StartupApproved\StartupFolder") }
    }
    foreach ($f in $folders) {
        Get-ChildItem -LiteralPath $f[1] -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' } | ForEach-Object {
            Write-Log ("  STARTUP {0} | {1} | {2} | (Startup folder)" -f (Get-StartupState $f[2] $_.Name), $f[0], $_.Name)
        }
    }
    Write-Log "FIX4a ---- end startup list ----"
} catch { Write-Log "FIX4a ERROR: $($_.Exception.Message)" }

# 4b ---------------------------------------------------------
try {
    $hp   = '8c5e7fda-e8bf-4a96-9a85-cf3a92e1a1c9'
    $gre  = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    $list = (powercfg /list) | Out-String
    $guid = $null
    $active = (powercfg /getactivescheme) | Out-String
    if ($list -match $hp) { $guid = $hp }
    elseif ($active -match '\((High performance|Ultimate Performance|FixRoutine High performance)\)' -and $active -match $gre) {
        $guid = $Matches[0]   # already on a high-performance copy, keep it
    }
    else {
        # some Win11 PCs hide High performance: reuse our copy, or make one
        $mine = ((powercfg /list) | Where-Object { $_ -match 'FixRoutine High performance' } | Select-Object -First 1)
        if ($mine -and $mine -match $gre) { $guid = $Matches[0] }
        else {
            $out = ((powercfg /duplicatescheme $hp 2>&1) | ForEach-Object { "$_" }) -join ' '
            if ($out -match $gre) {
                $guid = $Matches[0]
                powercfg /changename $guid 'FixRoutine High performance' | Out-Null
            }
        }
    }
    if ($guid) {
        powercfg /setactive $guid | Out-Null
        if (((powercfg /getactivescheme) | Out-String) -match $guid) { Write-Log "FIX4b power plan High performance active ($guid)" }
        else { Write-Log "FIX4b WARN: setactive did not stick ($guid)" }
    } else {
        # Modern Standby PCs (e.g. HP Pro Tower 400 G9) hide High performance:
        # use Settings > Power mode = Best performance (overlay) on the active plan instead
        $best = [guid]'ded574b5-45a0-4f42-8737-46345c09c238'
        Add-Type -Namespace FixRoutine -Name PowrProf -MemberDefinition @'
[DllImport("powrprof.dll")] public static extern uint PowerSetActiveOverlayScheme(System.Guid g);
[DllImport("powrprof.dll")] public static extern uint PowerGetEffectiveOverlayScheme(out System.Guid g);
'@ -ErrorAction SilentlyContinue
        # Power mode only exists on the Balanced plan
        $bal = '381b4222-f694-41f0-9685-ff5bb260df2e'
        if (((powercfg /getactivescheme) | Out-String) -notmatch $bal) { powercfg /setactive $bal | Out-Null }
        $rc  = [FixRoutine.PowrProf]::PowerSetActiveOverlayScheme($best)
        # same values Settings > Power mode writes (AC = plugged in, DC = battery)
        $pk = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
        Set-Reg $pk 'ActiveOverlayAcPowerScheme' $best.ToString() 'String'
        Set-Reg $pk 'ActiveOverlayDcPowerScheme' $best.ToString() 'String'
        Start-Sleep -Milliseconds 500
        $cur = [guid]::Empty
        [void][FixRoutine.PowrProf]::PowerGetEffectiveOverlayScheme([ref]$cur)
        $regAc = (Get-ItemProperty $pk -ErrorAction SilentlyContinue).ActiveOverlayAcPowerScheme
        $act = ((powercfg /getactivescheme) | Out-String).Trim()
        if ($regAc -eq $best.ToString()) {
            Write-Log "FIX4b no High performance plan -> Power mode = Best performance (api rc=$rc, effective=$cur, active: $act)"
        } else {
            Write-Log "FIX4b WARN: Power mode not set (api rc=$rc, effective=$cur, reg=$regAc, active: $act). duplicate said: $out"
        }
    }
} catch { Write-Log "FIX4b ERROR: $($_.Exception.Message)" }

# 4c ---------------------------------------------------------
try {
    foreach ($h in $userHives) {
        $cdm = "$h\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
        foreach ($n in 'SilentInstalledAppsEnabled','SystemPaneSuggestionsEnabled','SoftLandingEnabled',
                       'PreInstalledAppsEnabled','OemPreInstalledAppsEnabled','PreInstalledAppsEverEnabled',
                       'SubscribedContent-310093Enabled','SubscribedContent-338388Enabled','SubscribedContent-338389Enabled',
                       'SubscribedContent-338393Enabled','SubscribedContent-353694Enabled','SubscribedContent-353696Enabled') {
            Set-Reg $cdm $n 0
        }
        Set-Reg "$h\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" 'Start_IrisRecommendations' 0
        Set-Reg "$h\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" 'ShowSyncProviderNotifications' 0
        Set-Reg "$h\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement" 'ScoobeSystemSettingEnabled' 0
    }
    Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1
    Write-Log "FIX4c Windows tips / suggested apps / Start recommendations off ($($userHives.Count) user hive(s))"
} catch { Write-Log "FIX4c ERROR: $($_.Exception.Message)" }
}

# ------------------------------------------------------------
# FIX 5: (next fix goes here)
# ------------------------------------------------------------

$result = if ($issues.Count) { "PROBLEMS $($issues.Count)" } else { 'OK' }
Write-Log "===== fix end: $result ====="

# copy logs next to the bat (USB / share):
#   logs\<PC>_<serial>.txt  full history of that PC
#   logs\_SUMMARY.txt       one line per run (which PCs are done)
#   logs\_PROBLEMS.txt      every ERROR / WARN / SKIP line, to fix later
if ($env:BATDIR) {
    try {
        $central = Join-Path $env:BATDIR 'logs'
        New-Item -ItemType Directory -Force -Path $central -ErrorAction Stop | Out-Null
        Copy-Item -LiteralPath $logFile -Destination (Join-Path $central "$pcId.txt") -Force -ErrorAction Stop
        Add-Content -LiteralPath (Join-Path $central '_SUMMARY.txt') -Encoding UTF8 -ErrorAction Stop `
            -Value ("{0} | {1} | {2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $pcId, $result)
        if ($issues.Count) { Add-Content -LiteralPath (Join-Path $central '_PROBLEMS.txt') -Value $issues -Encoding UTF8 -ErrorAction Stop }
    } catch {
        Write-Host "Could not write logs to $central : $($_.Exception.Message)" -ForegroundColor Red
        Write-Host "Local log is at $logFile" -ForegroundColor Red
    }
}

Write-Host ""
if ($issues.Count) {
    Write-Host "RESULT: $($issues.Count) problem(s) on $pcId - see logs\_PROBLEMS.txt" -ForegroundColor Yellow
} else {
    Write-Host "RESULT: OK ($pcId)" -ForegroundColor Green
}

Write-Host ''
if (-not $env:FIX_NOPAUSE) { Read-Host 'Done. Press Enter to close' | Out-Null }