# Community Game Hub 1.3.4
# Windows PowerShell 5.1+ / WinForms. No game files are modified.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = "Stop"

$AppName = "Community Game Hub"
$Version = "1.3.4"
$Base = Join-Path $env:LOCALAPPDATA "CommunityGameHub"
$GamesFile = Join-Path $Base "games.json"
$SettingsFile = Join-Path $Base "settings.json"
$AdapterDir = Join-Path $Base "Adapters"
$ProfilesFile = Join-Path $Base "compatibility-profiles.json"
New-Item -ItemType Directory -Force -Path $Base,$AdapterDir | Out-Null

function Read-Json($path, $fallback) {
    try { if (Test-Path $path) { return (Get-Content -Raw -Path $path | ConvertFrom-Json) } } catch {}
    return $fallback
}
function Save-Games {
    $items = @()
    foreach ($g in $script:Games) { $items += [pscustomobject]@{Name=$g.Name; Exe=$g.Exe; Folder=$g.Folder; Engine=$g.Engine; Adapter=$g.Adapter;SteamAppId=$g.SteamAppId;Source=$g.Source;Networking=$g.Networking;Multiplayer=$g.Multiplayer;Compatibility=$g.Compatibility;InstallRequirements=$g.InstallRequirements;Rollback=$g.Rollback} }
    $items | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 $GamesFile
}
function Detect-Game($exe) {
    $folder = Split-Path $exe -Parent
    $files = @(Get-ChildItem -LiteralPath $folder -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 2500)
    $names = @($files | ForEach-Object { $_.Name })
    $unity = ($names -contains "UnityPlayer.dll") -or ($names -contains "GameAssembly.dll") -or (@($files | Where-Object { $_.FullName -match '\\_Data\\Managed\\Assembly-CSharp\.dll$' }).Count -gt 0)
    $unreal = (@($files | Where-Object { $_.Name -match '^(UE4|UE5|UnrealEditor|UnrealEngine)\.exe$' }).Count -gt 0) -or (@($files | Where-Object { $_.FullName -match '\\Content\\Paks\\' }).Count -gt 0)
    if ($unity) { return "Unity (detected)" }
    if ($unreal) { return "Unreal (possible)" }
    return "Unknown / custom"
}
function Get-SteamRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Steam'),
        (Join-Path $env:ProgramFiles 'Steam'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Steam')
    )
    foreach ($regPath in @('HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam')) {
        try { $v = (Get-ItemProperty -Path $regPath -ErrorAction Stop).SteamPath; if ($v) { $candidates += $v } } catch {}
    }
    foreach ($c in $candidates) { if ($c -and (Test-Path -LiteralPath $c) -and -not $roots.Contains([IO.Path]::GetFullPath($c))) { $roots.Add([IO.Path]::GetFullPath($c)) } }
    return @($roots)
}
function Get-SteamLibraryPaths($steamRoot) {
    $paths = New-Object System.Collections.Generic.List[string]
    $paths.Add($steamRoot)
    $vdf = Join-Path $steamRoot 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        $raw = Get-Content -LiteralPath $vdf -Raw -ErrorAction SilentlyContinue
        # Steam's modern VDF contains numbered objects with a "path" property.
        foreach ($m in [regex]::Matches($raw, '"path"\s*"([^"]+)"')) {
            $candidate = $m.Groups[1].Value -replace '\\\\','\'
            if ((Test-Path -LiteralPath $candidate) -and -not $paths.Contains($candidate)) { $paths.Add($candidate) }
        }
        # Legacy libraryfolders.vdf format: numeric key followed by quoted path.
        foreach ($m in [regex]::Matches($raw, '"\d+"\s*"([A-Za-z]:\\[^"]+)"')) {
            $candidate = $m.Groups[1].Value -replace '\\\\','\'
            if ((Test-Path -LiteralPath $candidate) -and -not $paths.Contains($candidate)) { $paths.Add($candidate) }
        }
    }
    return @($paths)
}
function Get-SteamInstalledGames {
    $found = @()
    foreach ($root in (Get-SteamRoots)) {
        foreach ($library in (Get-SteamLibraryPaths $root)) {
            $apps = Join-Path $library 'steamapps'
            if (-not (Test-Path -LiteralPath $apps)) { continue }
            foreach ($manifest in (Get-ChildItem -LiteralPath $apps -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
                try {
                    $raw = Get-Content -LiteralPath $manifest.FullName -Raw
                    $id = [regex]::Match($raw, '"appid"\s*"(\d+)"').Groups[1].Value
                    $name = [regex]::Match($raw, '"name"\s*"([^"]+)"').Groups[1].Value
                    $dir = [regex]::Match($raw, '"installdir"\s*"([^"]+)"').Groups[1].Value
                    if (-not $id -or -not $name -or -not $dir) { continue }
                    $folder = Join-Path (Join-Path $apps 'common') $dir
                    if (-not (Test-Path -LiteralPath $folder)) { continue }
                    $exe = Get-ChildItem -LiteralPath $folder -Filter '*.exe' -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^(unins|crash|UnityCrash|vc_redist|dxsetup)' } | Sort-Object Length -Descending | Select-Object -First 1
                    if (-not $exe) { $exe = Get-ChildItem -LiteralPath $folder -Filter '*.exe' -File -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch '^(unins|crash|UnityCrash|vc_redist|dxsetup)' } | Sort-Object Length -Descending | Select-Object -First 1 }
                    $exePath = if ($exe) { $exe.FullName } else { $null }
                    $engine = if ($exePath) { Detect-Game $exePath } else { 'Not detected' }
                    $found += [pscustomobject]@{Name=$name;Exe=$exePath;Folder=$folder;Engine=$engine;Adapter='Not installed';SteamAppId=$id;Source='Steam';Networking='Unknown';Multiplayer='Unknown';Compatibility='Unassessed';InstallRequirements='Steam installation detected';Rollback='Not validated'}
                } catch {}
            }
        }
    }
    return @($found)
}
function Get-GameProfile($game) {
    $profiles = @(Read-Json $ProfilesFile @())
    $profile = $profiles | Where-Object { ($_.SteamAppId -and $_.SteamAppId -eq $game.SteamAppId) -or ($_.Name -and $_.Name -eq $game.Name) } | Select-Object -First 1
    if ($profile) { return $profile }
    return [pscustomobject]@{Networking='Unknown / requires research';Multiplayer='Unknown';Compatibility='Unassessed';InstallationRequirements='Existing game installation; no game files modified';Rollback='Not validated';ProfileStatus='Unverified'}
}
function Import-SteamGames {
    $detected = @(Get-SteamInstalledGames)
    $added = 0
    foreach ($g in $detected) {
        if (-not ($script:Games | Where-Object { ($_.SteamAppId -and $_.SteamAppId -eq $g.SteamAppId) -or $_.Exe -eq $g.Exe })) { $script:Games += $g; $added++ }
    }
    Save-Games; Refresh-List
    if ($status) { $status.Text = "Steam scan complete: $($detected.Count) installed games detected; $added added." }
}

function Refresh-List {
    $list.Items.Clear()
    foreach ($g in $script:Games) { [void]$list.Items.Add("$($g.Name)  |  $($g.Engine)  |  $($g.Adapter)") }
    if ($list.Items.Count -gt 0) { $list.SelectedIndex = 0 }
}
function Selected-Game {
    if ($list.SelectedIndex -lt 0 -or $list.SelectedIndex -ge $script:Games.Count) { return $null }
    return $script:Games[$list.SelectedIndex]
}
function Add-Game {
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Filter = "Windows game executable (*.exe)|*.exe"
    $d.Title = "Select the game's main executable"
    if ($d.ShowDialog() -ne "OK") { return }
    $exe = $d.FileName
    $name = [IO.Path]::GetFileNameWithoutExtension($exe)
    $engine = Detect-Game $exe
    $script:Games += [pscustomobject]@{Name=$name;Exe=$exe;Folder=(Split-Path $exe -Parent);Engine=$engine;Adapter="Not installed"}
    Save-Games; Refresh-List
    $details.Text = "Added $name`r`nEngine scan: $engine`r`nIntegration: not validated. Detection identifies likely engine files; it does not prove rollback compatibility."
}
$script:DownloadClient = $null
$script:DownloadCancelled = $false
function Set-DownloadUi($visible, $text) {
    $progressPanel.Visible = $visible
    if ($visible) { $progressPanel.BringToFront() }
    $downloadStatus.Text = $text
    $downloadProgress.Value = 0
    $downloadPercent.Text = "0%"
    $downloadMetrics.Text = "0 MB / 0 MB    •    -- MB/s    •    ETA --:--"
}
function Check-Updates {
    $defaultManifest = "https://bighazi.github.io/rift-link-updates/manifest.json"
    $settings = Read-Json $SettingsFile ([pscustomobject]@{ManifestUrl=$defaultManifest})
    if ([string]::IsNullOrWhiteSpace($settings.ManifestUrl)) {
        $settings.ManifestUrl = $defaultManifest
        ([pscustomobject]@{ManifestUrl=$defaultManifest} | ConvertTo-Json) | Set-Content -Encoding UTF8 $SettingsFile
    }
    try {
        if (-not ([string]$settings.ManifestUrl).StartsWith("https://", [StringComparison]::OrdinalIgnoreCase)) { throw "The update manifest must use HTTPS." }
        $manifest = Invoke-RestMethod -Uri $settings.ManifestUrl -TimeoutSec 15
        if ($manifest.product -ne "Community Game Hub") { throw "Manifest product mismatch. Expected Community Game Hub." }
        if ($manifest.platform -and $manifest.platform -ne "windows") { throw "This update is not for Windows." }
        if ($manifest.channel -and $manifest.channel -ne "stable") { throw "This launcher is configured for the stable channel." }
        if (-not $manifest.version -or -not $manifest.downloadUrl -or -not $manifest.sha256) { throw "Manifest needs product, version, downloadUrl, and sha256." }
        if (-not ([string]$manifest.downloadUrl).StartsWith("https://", [StringComparison]::OrdinalIgnoreCase)) { throw "The update package URL must use HTTPS." }
        if ([string]$manifest.sha256 -notmatch '^[A-Fa-f0-9]{64}$') { throw "Manifest SHA-256 must be exactly 64 hexadecimal characters." }
        try { $remoteVersion = [version]$manifest.version } catch { throw "Manifest version is not a valid numeric version." }
        if ($remoteVersion -le [version]$Version) { $status.Text = "Launcher is up to date ($Version)."; return }
        if ($manifest.minimumVersion -and ([version]$Version -lt [version]$manifest.minimumVersion)) { throw "This update requires launcher version $($manifest.minimumVersion) or newer." }
        $answer = [System.Windows.Forms.MessageBox]::Show("Community Game Hub $($manifest.version) is available. Download and install it now?","Launcher update",[System.Windows.Forms.MessageBoxButtons]::YesNo,[System.Windows.Forms.MessageBoxIcon]::Information)
        if ($answer -ne "Yes") { $status.Text = "Update postponed."; return }
        $zip = Join-Path $env:TEMP "CommunityGameHub-update.zip"
        if (Test-Path $zip) { Remove-Item $zip -Force -ErrorAction SilentlyContinue }
        $script:DownloadCancelled = $false
        Set-DownloadUi $true "Connecting to update server..."
        $cancelButton.Enabled = $true
        $script:DownloadClient = New-Object System.Net.WebClient
        $script:DownloadClient.Headers.Add("User-Agent", "CommunityGameHub-Updater/1.2.6")
        $script:DownloadStart = Get-Date
        $script:LastProgressTime = $script:DownloadStart
        $script:LastProgressBytes = 0L
        $script:DownloadClient.add_DownloadProgressChanged({
            param($sender,$e)
            if ($e.TotalBytesToReceive -gt 0) {
                $downloadProgress.Value = [Math]::Min(100,[Math]::Max(0,$e.ProgressPercentage))
                $downloadPercent.Text = "$($e.ProgressPercentage)%"
                $received = [double]$e.BytesReceived; $total = [double]$e.TotalBytesToReceive
                $elapsed = [Math]::Max(0.1,((Get-Date)-$script:DownloadStart).TotalSeconds)
                $speed = ($received/1MB)/$elapsed
                $remaining = if ($speed -gt 0) { [Math]::Max(0,($total-$received)/1MB/$speed) } else { 0 }
                $eta = [TimeSpan]::FromSeconds($remaining)
                $downloadMetrics.Text = ('{0:N1} MB / {1:N1} MB    •    {2:N2} MB/s    •    ETA {3:mm\:ss}' -f ($received/1MB),($total/1MB),$speed,$eta)
                $downloadStatus.Text = "Downloading Community Game Hub $($manifest.version)..."
            } else { $downloadStatus.Text = "Downloading update..." }
            [System.Windows.Forms.Application]::DoEvents()
        })
        $script:DownloadClient.DownloadFileAsync([Uri]$manifest.downloadUrl,$zip)
        while ($script:DownloadClient.IsBusy) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 80
        }
        $cancelButton.Enabled = $false
        if ($script:DownloadCancelled) { if(Test-Path $zip){Remove-Item $zip -Force -ErrorAction SilentlyContinue}; Set-DownloadUi $false "Download cancelled. Partial file removed."; $status.Text="Update cancelled."; return }
        if (-not (Test-Path $zip)) { throw "The update download did not produce a package." }
        $downloadStatus.Text = "Verifying download..."; $downloadPercent.Text = "100%"; $downloadProgress.Value=100; [System.Windows.Forms.Application]::DoEvents()
        $actual = (Get-FileHash -Path $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne ([string]$manifest.sha256).ToLowerInvariant()) { Remove-Item $zip -Force -ErrorAction SilentlyContinue; throw "Update hash did not match. Installation cancelled." }
        $downloadStatus.Text = "Checksum verified. Preparing installation..."; [System.Windows.Forms.Application]::DoEvents()
        $stage = Join-Path $env:TEMP "CommunityGameHub-update"
        if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
        Expand-Archive -Path $zip -DestinationPath $stage -Force
        $launcherFile = Get-ChildItem -Path $stage -Filter "CommunityGameHub.ps1" -File -Recurse | Select-Object -First 1
        if (-not $launcherFile) { throw "Update ZIP does not contain CommunityGameHub.ps1." }
        $payload = $launcherFile.Directory.FullName
        $installRoot = (Split-Path -Parent $PSCommandPath)
        $apply = Join-Path $env:TEMP "Apply-CommunityGameHubUpdate.ps1"
        $sourceLiteral = $payload.Replace("'", "''"); $targetLiteral = $installRoot.Replace("'", "''")
        $launcherLiteral = (Join-Path $installRoot "CommunityGameHub.ps1").Replace("'", "''")
        $launcherPid = $PID
        @"
`$ErrorActionPreference = 'Stop'
`$source = '$sourceLiteral'; `$target = '$targetLiteral'; `$launcher = '$launcherLiteral'
`$parentPid = $launcherPid
`$log = Join-Path `$env:TEMP 'CommunityGameHub-update.log'
try {
    # Wait for the original launcher process to exit before replacing its files.
    for (`$i = 0; `$i -lt 90; `$i++) {
        if (-not (Get-Process -Id `$parentPid -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 500
    }
    if (Get-Process -Id `$parentPid -ErrorAction SilentlyContinue) { throw 'The launcher did not close in time; update was not applied.' }
    `$backup = Join-Path `$env:TEMP ('CommunityGameHub-backup-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path `$backup | Out-Null
    if (-not (Test-Path `$target)) { throw 'Install folder is missing; cannot create a recovery backup.' }
    Copy-Item -Path (Join-Path `$target '*') -Destination `$backup -Recurse -Force -ErrorAction Stop
    if (-not (Test-Path (Join-Path `$backup 'CommunityGameHub.ps1'))) { throw 'Backup verification failed; update was not applied.' }
    try {
        Copy-Item -Path (Join-Path `$source '*') -Destination `$target -Recurse -Force -ErrorAction Stop
        if (-not (Test-Path `$launcher)) { throw 'Updated launcher script is missing after file copy.' }
        # Start the updated launcher and verify that its process survives startup.
        # Monitor the actual PowerShell launcher process, not wscript.exe.
        # The VBS wrapper exits immediately after spawning PowerShell, so monitoring
        # wscript would produce a false startup-failure result.
        `$newProc = Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',`$launcher)
        Start-Sleep -Seconds 8
        `$newProc.Refresh()
        if (`$newProc.HasExited) { throw 'Updated launcher exited during startup validation.' }
        'Update applied; launcher process survived startup validation. Backup: ' + `$backup | Set-Content -Path `$log -Encoding UTF8
    } catch {
        `$installError = `$_.Exception.Message
        try {
            Get-ChildItem -LiteralPath `$target -Force | Remove-Item -Recurse -Force -ErrorAction Stop
            Copy-Item -Path (Join-Path `$backup '*') -Destination `$target -Recurse -Force -ErrorAction Stop
            if (-not (Test-Path `$launcher)) { throw 'Restored launcher script is missing.' }
            # Relaunch the restored launcher directly so the helper does not
            # mistake the short-lived VBS wrapper for the application process.
            Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',`$launcher)
            ('Update failed; previous version restored and relaunched. Cause: ' + `$installError + '. Backup: ' + `$backup) | Set-Content -Path `$log -Encoding UTF8
        } catch {
            ('CRITICAL: update failed and automatic restoration failed. Original error: ' + `$installError + '. Recovery error: ' + `$_.Exception.Message + '. Backup retained at: ' + `$backup) | Set-Content -Path `$log -Encoding UTF8
            exit 2
        }
    }
} catch {
    ('Update failed: ' + `$_.Exception.Message) | Set-Content -Path `$log -Encoding UTF8
    exit 1
}
"@ | Set-Content -Encoding UTF8 $apply
        $applyVbs = Join-Path $env:TEMP "Apply-CommunityGameHubUpdate.vbs"
        $escapedApply = $apply.Replace('"','""')
        @"
Set sh = CreateObject("WScript.Shell")
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$escapedApply""", 0, False
"@ | Set-Content -Encoding ASCII $applyVbs
        $status.Text = "Verified update downloaded. Applying update..."
        Set-DownloadUi $false "Update verified. Installing..."
        Start-Process -FilePath "wscript.exe" -ArgumentList "`"$applyVbs`"" -WindowStyle Hidden
        $form.Close()
    } catch {
        if ($script:DownloadClient -and $script:DownloadClient.IsBusy) { $script:DownloadClient.CancelAsync() }
        $cancelButton.Enabled = $false
        [System.Windows.Forms.MessageBox]::Show("Update check/install failed:`r`n$($_.Exception.Message)","Updater","OK","Warning") | Out-Null
        $status.Text = "Update failed. Existing launcher was not intentionally modified."
    }
}

$loaded = Read-Json $GamesFile @()
$script:Games = @($loaded | ForEach-Object { [pscustomobject]@{Name=$_.Name;Exe=$_.Exe;Folder=$_.Folder;Engine=$_.Engine;Adapter=$_.Adapter;SteamAppId=$_.SteamAppId;Source=$_.Source;Networking=$_.Networking;Multiplayer=$_.Multiplayer;Compatibility=$_.Compatibility;InstallRequirements=$_.InstallRequirements;Rollback=$_.Rollback} })

$form = New-Object Windows.Forms.Form
$form.Text = "$AppName $Version"
$form.Size = New-Object Drawing.Size(1120,860)
$form.MinimumSize = New-Object Drawing.Size(1040,820)
$form.StartPosition = "CenterScreen"
$form.BackColor = [Drawing.Color]::FromArgb(22,25,33)
$form.ForeColor = [Drawing.Color]::White
$font = New-Object Drawing.Font("Segoe UI",10)
$form.Font = $font

$title = New-Object Windows.Forms.Label
$title.Text = "COMMUNITY GAME HUB"
$title.Font = New-Object Drawing.Font("Segoe UI",22,[Drawing.FontStyle]::Bold)
$title.Location = New-Object Drawing.Point(24,18); $title.Size = New-Object Drawing.Size(650,42)
$form.Controls.Add($title)
$sub = New-Object Windows.Forms.Label
$sub.Text = "Steam game discovery • compatibility profiles • shared integration tools"
$sub.Location = New-Object Drawing.Point(27,62); $sub.Size = New-Object Drawing.Size(850,25)
$sub.ForeColor = [Drawing.Color]::LightGray; $form.Controls.Add($sub)

$tabs = New-Object Windows.Forms.TabControl
$tabs.Location = New-Object Drawing.Point(22,102); $tabs.Size = New-Object Drawing.Size(1060,550)
$form.Controls.Add($tabs)
foreach ($n in @("MY GAMES","COMPATIBILITY CENTER","INTEGRATION BRIDGE","ROLLBACK SDK","SETTINGS")) {
    $t = New-Object Windows.Forms.TabPage; $t.Text=$n; $t.BackColor=[Drawing.Color]::FromArgb(31,35,46); $t.ForeColor=[Drawing.Color]::White; $tabs.TabPages.Add($t)
}
# My Games
$p=$tabs.TabPages[0]
$list=New-Object Windows.Forms.ListBox; $list.Location=New-Object Drawing.Point(18,20); $list.Size=New-Object Drawing.Size(650,420); $list.BackColor=[Drawing.Color]::FromArgb(17,20,27); $list.ForeColor=[Drawing.Color]::White; $p.Controls.Add($list)
$details=New-Object Windows.Forms.TextBox; $details.Multiline=$true; $details.ReadOnly=$true; $details.ScrollBars="Vertical"; $details.Location=New-Object Drawing.Point(690,20); $details.Size=New-Object Drawing.Size(340,420); $details.BackColor=[Drawing.Color]::FromArgb(17,20,27); $details.ForeColor=[Drawing.Color]::White; $details.Text="Select a game to view its status."; $p.Controls.Add($details)
function Button($parent,$text,$x,$y,$w,$action) {
    $b=New-Object Windows.Forms.Button; $b.Text=$text; $b.Location=New-Object Drawing.Point($x,$y); $b.Size=New-Object Drawing.Size($w,38); $b.FlatStyle="Flat"; $b.BackColor=[Drawing.Color]::FromArgb(56,92,150); $b.ForeColor=[Drawing.Color]::White; $b.Add_Click($action); $parent.Controls.Add($b); return $b
}
[void](Button $p "Add installed game" 18 458 170 {Add-Game})
[void](Button $p "Launch selected" 200 458 170 {
    $g=Selected-Game
    if ($g) {
        if ($g.Exe -and (Test-Path -LiteralPath $g.Exe)) {
            Start-Process -FilePath $g.Exe -WorkingDirectory $g.Folder
        } elseif ($g.SteamAppId) {
            Start-Process -FilePath ("steam://run/{0}" -f $g.SteamAppId)
        } else {
            [Windows.Forms.MessageBox]::Show("No launch executable was identified for this game.","Community Game Hub") | Out-Null
        }
    }
})
[void](Button $p "Remove selected" 382 458 170 {
    if ($list.SelectedIndex -ge 0) { $script:Games=@($script:Games | Where-Object { $_.Exe -ne (Selected-Game).Exe }); Save-Games; Refresh-List }
})
[void](Button $p "Open game folder" 564 458 170 { $g=Selected-Game; if($g -and (Test-Path $g.Folder)){Start-Process explorer.exe $g.Folder} })
[void](Button $p "Detect Steam games" 746 458 190 { Import-SteamGames })
$list.Add_SelectedIndexChanged({$g=Selected-Game;if($g){$profile=Get-GameProfile $g;$details.Text="Name: $($g.Name)`r`nSource: $($g.Source)`r`nSteam App ID: $($g.SteamAppId)`r`nExecutable: $($g.Exe)`r`nEngine: $($g.Engine)`r`nAdapter: $($g.Adapter)`r`n`r`nNETWORKING: $($profile.Networking)`r`nMULTIPLAYER: $($profile.Multiplayer)`r`nCOMPATIBILITY: $($profile.Compatibility)`r`nINSTALL REQUIREMENTS: $($profile.InstallationRequirements)`r`nROLLBACK: $($profile.Rollback)`r`nPROFILE STATUS: $($profile.ProfileStatus)`r`n`r`nProfiles are informational until individually verified. Detection does not prove online or rollback compatibility."}})
# Compatibility
$p=$tabs.TabPages[1]
$h=New-Object Windows.Forms.Label; $h.Text="AUTOMATIC COMPATIBILITY SCAN";$h.Font=New-Object Drawing.Font("Segoe UI",16,[Drawing.FontStyle]::Bold);$h.Location='22,20';$h.Size='600,32';$p.Controls.Add($h)
$compat=New-Object Windows.Forms.TextBox;$compat.Multiline=$true;$compat.ReadOnly=$true;$compat.ScrollBars="Vertical";$compat.Location='22,65';$compat.Size='990,390';$compat.BackColor=[Drawing.Color]::FromArgb(17,20,27);$compat.ForeColor=[Drawing.Color]::White;$compat.Text="Steam detection reads Steam libraryfolders.vdf and appmanifest files. Engine detection is heuristic. Per-game profiles report networking, multiplayer, compatibility, installation requirements, and rollback status. Unknown values remain unverified; no game files are modified."; $p.Controls.Add($compat)
[void](Button $p "Scan game library" 22 475 190 {$lines=@();foreach($g in $script:Games){$pr=Get-GameProfile $g;$lines += "$($g.Name)`r`n  Engine: $($g.Engine)`r`n  Networking: $($pr.Networking)`r`n  Multiplayer: $($pr.Multiplayer)`r`n  Compatibility: $($pr.Compatibility)`r`n  Installation: $($pr.InstallationRequirements)`r`n  Rollback: $($pr.Rollback)`r`n  Profile: $($pr.ProfileStatus)`r`n"};$compat.Text=($lines -join "`r`n");if(!$lines){$compat.Text="No games added yet."}})
# Bridge
$p=$tabs.TabPages[2]
$bridge=New-Object Windows.Forms.TextBox;$bridge.Multiline=$true;$bridge.ReadOnly=$true;$bridge.ScrollBars="Vertical";$bridge.Location='22,20';$bridge.Size='990,480';$bridge.BackColor=[Drawing.Color]::FromArgb(17,20,27);$bridge.ForeColor=[Drawing.Color]::White
$bridge.Text=@"
UNIVERSAL GAME INTEGRATION BRIDGE (UGIB)

Purpose
A stable contract between the launcher, shared rollback core, and game-specific adapters.

Adapter lifecycle
1. Discover game and adapter metadata.
2. Validate adapter version, game build range, architecture, and declared capabilities.
3. Start adapter in an isolated helper process (planned runtime).
4. Bind frame input, state capture/restore, deterministic step, checksum, and cleanup.
5. Enable rollback only when required capabilities pass validation.

Compatibility classes
NATIVE  - game already exposes rollback/state hooks.
SDK     - game integrates the shared SDK.
PLUGIN  - supported plugin/mod interface exposes the required hooks.
CUSTOM  - a game-specific adapter is required.
UNSUPPORTED - required hooks cannot be accessed safely.

This build implements the manifest and discovery foundation. It does NOT inject DLLs or claim arbitrary games can be made rollback-compatible.
"@
$p.Controls.Add($bridge)
# SDK
$p=$tabs.TabPages[3]
$sdk=New-Object Windows.Forms.TextBox;$sdk.Multiline=$true;$sdk.ReadOnly=$true;$sdk.ScrollBars="Vertical";$sdk.Location='22,20';$sdk.Size='990,480';$sdk.BackColor=[Drawing.Color]::FromArgb(17,20,27);$sdk.ForeColor=[Drawing.Color]::White
$sdk.Text="Shared rollback runtime source and SDK contract are included under Runtime and SDK\`r\`nCore responsibilities: frame timeline, input packets, prediction, rollback scheduling, state checksums, transport abstraction, diagnostics and replay.`r\`n\`r\`nAdapter must provide: frame-indexed input, deterministic advance, serialize state, restore state, checksum, lifecycle.`r\`n\`r\`nRushdown Revolt: first integration profile is a discovery/architecture placeholder. Existing Steam P2P and in-game rollback should be preserved; no game patch is included in this build.`r\`n\`r\`nUnreal/custom adapters: design contracts and sample scaffolding included; runtime adapters are not yet implemented."
$p.Controls.Add($sdk)
# Settings
$p=$tabs.TabPages[4]
$sl=New-Object Windows.Forms.Label;$sl.Text="Launcher update manifest URL (HTTPS JSON)";$sl.Location='22,30';$sl.Size='500,25';$p.Controls.Add($sl)
$url=New-Object Windows.Forms.TextBox;$url.Location='22,62';$url.Size='900,30';$url.Text=(Read-Json $SettingsFile ([pscustomobject]@{ManifestUrl="https://bighazi.github.io/rift-link-updates/manifest.json"})).ManifestUrl;if([string]::IsNullOrWhiteSpace($url.Text)){$url.Text="https://bighazi.github.io/rift-link-updates/manifest.json"};$p.Controls.Add($url)
[void](Button $p "Save update settings" 22 112 190 {$o=[pscustomobject]@{ManifestUrl=$url.Text.Trim()};$o|ConvertTo-Json|Set-Content -Encoding UTF8 $SettingsFile;$status.Text="Updater settings saved."})
[void](Button $p "Check for updates now" 225 112 190 {Check-Updates})
$note=New-Object Windows.Forms.Label;$note.Text="On every launcher start, the updater checks the Community Game Hub stable-channel manifest. A newer package is downloaded, SHA-256 verified, staged, then applied after the launcher exits. Leave blank to disable network checks."; $note.Location='22,175';$note.Size='920,65';$p.Controls.Add($note)
$progressPanel=New-Object Windows.Forms.Panel;$progressPanel.Location=New-Object Drawing.Point(24,665);$progressPanel.Size=New-Object Drawing.Size(1040,105);$progressPanel.Anchor=[Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right -bor [Windows.Forms.AnchorStyles]::Bottom;$progressPanel.BackColor=[Drawing.Color]::FromArgb(31,35,46);$progressPanel.Visible=$false;$form.Controls.Add($progressPanel)
$downloadStatus=New-Object Windows.Forms.Label;$downloadStatus.Location='12,8';$downloadStatus.Size='760,22';$downloadStatus.Text='Ready to download';$progressPanel.Controls.Add($downloadStatus)
$downloadProgress=New-Object Windows.Forms.ProgressBar;$downloadProgress.Location='12,34';$downloadProgress.Size='820,18';$downloadProgress.Minimum=0;$downloadProgress.Maximum=100;$progressPanel.Controls.Add($downloadProgress)
$downloadPercent=New-Object Windows.Forms.Label;$downloadPercent.Location='840,31';$downloadPercent.Size='55,24';$downloadPercent.Text='0%';$progressPanel.Controls.Add($downloadPercent)
$downloadMetrics=New-Object Windows.Forms.Label;$downloadMetrics.Location='12,60';$downloadMetrics.Size='790,22';$downloadMetrics.Text='0 MB / 0 MB    •    -- MB/s    •    ETA --:--';$progressPanel.Controls.Add($downloadMetrics)
$cancelButton=New-Object Windows.Forms.Button;$cancelButton.Text='Cancel Download';$cancelButton.Location='850,58';$cancelButton.Size='175,30';$cancelButton.Enabled=$false;$progressPanel.Controls.Add($cancelButton)
$cancelButton.Add_Click({ if($script:DownloadClient -and $script:DownloadClient.IsBusy){$script:DownloadCancelled=$true;$script:DownloadClient.CancelAsync();$downloadStatus.Text='Cancelling download...';$cancelButton.Enabled=$false} })
$status=New-Object Windows.Forms.Label;$status.Text='Updater: checking configuration...';$status.Location=New-Object Drawing.Point(24,775);$status.Size=New-Object Drawing.Size(1000,22);$status.Anchor=[Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right -bor [Windows.Forms.AnchorStyles]::Bottom;$status.ForeColor=[Drawing.Color]::LightSkyBlue;$form.Controls.Add($status)
Refresh-List
$form.Add_Shown({ try { Import-SteamGames } catch { $status.Text = "Steam scan unavailable: $($_.Exception.Message)" } })
$form.Add_Shown({ Check-Updates })
[void]$form.ShowDialog()
