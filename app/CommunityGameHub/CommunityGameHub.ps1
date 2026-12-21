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


# ---------------- PHASE 12 UI: MIDNIGHT / ELECTRIC BLUE ----------------
# Existing Steam discovery, compatibility profiles and updater functions
# above this point are retained. This replaces the original fixed tab layout.

$loaded = Read-Json $GamesFile @()
$script:Games = @($loaded | ForEach-Object {
    [pscustomobject]@{
        Name=$_.Name; Exe=$_.Exe; Folder=$_.Folder; Engine=$_.Engine
        Adapter=$_.Adapter; SteamAppId=$_.SteamAppId; Source=$_.Source
        Networking=$_.Networking; Multiplayer=$_.Multiplayer
        Compatibility=$_.Compatibility; InstallRequirements=$_.InstallRequirements
        Rollback=$_.Rollback
    }
})

$script:Ui = @{
    Bg       = [Drawing.Color]::FromArgb(8,10,16)
    Surface  = [Drawing.Color]::FromArgb(15,19,30)
    Surface2 = [Drawing.Color]::FromArgb(21,28,47)
    Surface3 = [Drawing.Color]::FromArgb(27,36,61)
    Line     = [Drawing.Color]::FromArgb(48,59,88)
    Blue     = [Drawing.Color]::FromArgb(76,112,255)
    BlueSoft = [Drawing.Color]::FromArgb(35,52,104)
    Text     = [Drawing.Color]::FromArgb(241,244,252)
    Muted    = [Drawing.Color]::FromArgb(151,162,187)
    Green    = [Drawing.Color]::FromArgb(76,224,158)
}
$script:Fonts = @{
    Brand = New-Object Drawing.Font("Segoe UI",18,[Drawing.FontStyle]::Bold)
    Hero = New-Object Drawing.Font("Segoe UI Semibold",30,[Drawing.FontStyle]::Bold)
    Section = New-Object Drawing.Font("Segoe UI Semibold",17,[Drawing.FontStyle]::Bold)
    Card = New-Object Drawing.Font("Segoe UI Semibold",12,[Drawing.FontStyle]::Bold)
    Body = New-Object Drawing.Font("Segoe UI",10)
    Small = New-Object Drawing.Font("Segoe UI",8.5)
    Tiny = New-Object Drawing.Font("Consolas",8)
}
function New-UiLabel($text,$font,$fore,$x,$y,$w,$h) {
    $l = New-Object Windows.Forms.Label
    $l.Text=$text; $l.Font=$font; $l.ForeColor=$fore
    $l.Location=New-Object Drawing.Point($x,$y)
    $l.Size=New-Object Drawing.Size($w,$h)
    $l.AutoEllipsis=$true
    return $l
}
function New-UiPanel($parent,$x,$y,$w,$h,$color,$border=$false) {
    $p=New-Object Windows.Forms.Panel
    $p.Location=New-Object Drawing.Point($x,$y)
    $p.Size=New-Object Drawing.Size($w,$h)
    $p.BackColor=$color
    if($border){$p.BorderStyle=[Windows.Forms.BorderStyle]::FixedSingle}
    $parent.Controls.Add($p)
    return $p
}
function New-UiButton($parent,$text,$x,$y,$w,$h,$primary,$action) {
    $b=New-Object Windows.Forms.Button
    $b.Text=$text; $b.Location=New-Object Drawing.Point($x,$y); $b.Size=New-Object Drawing.Size($w,$h)
    $b.FlatStyle=[Windows.Forms.FlatStyle]::Flat
    $b.FlatAppearance.BorderSize=1
    $b.FlatAppearance.BorderColor=if($primary){$script:Ui.Blue}else{$script:Ui.Line}
    $b.BackColor=if($primary){$script:Ui.Blue}else{$script:Ui.Surface3}
    $b.ForeColor=$script:Ui.Text
    $b.Font=New-Object Drawing.Font("Segoe UI Semibold",9,[Drawing.FontStyle]::Bold)
    $b.Cursor=[Windows.Forms.Cursors]::Hand
    $b.Add_Click($action)
    $parent.Controls.Add($b)
    return $b
}
function Set-Page($name) {
    foreach($key in $script:Pages.Keys){$script:Pages[$key].Visible=($key -eq $name)}
    foreach($key in $script:NavButtons.Keys){
        $active=($key -eq $name)
        $script:NavButtons[$key].BackColor=if($active){$script:Ui.BlueSoft}else{$script:Ui.Bg}
        $script:NavButtons[$key].ForeColor=if($active){$script:Ui.Text}else{$script:Ui.Muted}
        $script:NavButtons[$key].FlatAppearance.BorderSize=if($active){1}else{0}
        $script:NavButtons[$key].FlatAppearance.BorderColor=$script:Ui.Blue
    }
    $script:CurrentPage=$name
}
function Update-GameDetails {
    $g=Selected-Game
    if(-not $g){$details.Text="Select a game to view its launch and compatibility information.";return}
    $profile=Get-GameProfile $g
    $nl=[Environment]::NewLine
    $details.Text=(@(
        $g.Name,"","SOURCE        $($g.Source)","STEAM APP ID  $($g.SteamAppId)","ENGINE        $($g.Engine)","ADAPTER       $($g.Adapter)","",
        "NETWORKING    $($profile.Networking)","MULTIPLAYER   $($profile.Multiplayer)",
        "COMPATIBILITY $($profile.Compatibility)","ROLLBACK      $($profile.Rollback)","PROFILE       $($profile.ProfileStatus)","",
        "Profile information remains unverified until supported by evidence."
    ) -join $nl)
}
$script:VisibleGames = @()
function Selected-Game {
    if(-not $list -or $list.SelectedIndex -lt 0 -or $list.SelectedIndex -ge $script:VisibleGames.Count){return $null}
    return $script:VisibleGames[$list.SelectedIndex]
}
function Refresh-List {
    if(-not $list){return}
    $script:VisibleGames = @($script:Games)
    $list.BeginUpdate();$list.Items.Clear()
    foreach($g in $script:VisibleGames){[void]$list.Items.Add("$($g.Name)  |  $($g.Engine)  |  $($g.Adapter)")}
    $list.EndUpdate()
    if($list.Items.Count -gt 0){$list.SelectedIndex=0}
    if($script:GameCountLabel){$script:GameCountLabel.Text="$($script:Games.Count) GAMES IN LIBRARY"}
    if($script:HomeGameCount){$script:HomeGameCount.Text="$($script:Games.Count)"}
    if($script:RecentGameLabel){if($script:Games.Count){$script:RecentGameLabel.Text=$script:Games[0].Name}else{$script:RecentGameLabel.Text="No games added yet"}}
    Update-GameDetails
}
function Add-Game {
    $d=New-Object Windows.Forms.OpenFileDialog
    $d.Filter="Windows game executable (*.exe)|*.exe";$d.Title="Select the game's main executable"
    if($d.ShowDialog() -ne "OK"){return}
    $exe=$d.FileName;$name=[IO.Path]::GetFileNameWithoutExtension($exe);$engine=Detect-Game $exe
    $script:Games+= [pscustomobject]@{
        Name=$name;Exe=$exe;Folder=(Split-Path $exe -Parent);Engine=$engine;Adapter="Not installed"
        SteamAppId=$null;Source="Manual";Networking="Unknown";Multiplayer="Unknown"
        Compatibility="Unassessed";InstallRequirements="Existing game installation";Rollback="Not validated"
    }
    Save-Games;Refresh-List
    $status.Text="Added $name. Compatibility remains unverified until a game-specific profile is validated."
}
function Launch-SelectedGame {
    $g=Selected-Game
    if(-not $g){[Windows.Forms.MessageBox]::Show("Select a game first.","Community Game Hub")|Out-Null;return}
    if($g.Exe -and (Test-Path -LiteralPath $g.Exe)){
        Start-Process -FilePath $g.Exe -WorkingDirectory $g.Folder
        $status.Text="Launching $($g.Name)..."
    }elseif($g.SteamAppId){
        Start-Process -FilePath ("steam://run/{0}" -f $g.SteamAppId)
        $status.Text="Sending launch request to Steam for $($g.Name)..."
    }else{[Windows.Forms.MessageBox]::Show("No launch executable was identified for this game.","Community Game Hub")|Out-Null}
}
function Build-CompatibilityReport {
    $nl=[Environment]::NewLine;$lines=@()
    foreach($g in $script:Games){
        $pr=Get-GameProfile $g
        $lines+=("{0}{1}  Engine: {2}{1}  Networking: {3}{1}  Multiplayer: {4}{1}  Compatibility: {5}{1}  Installation: {6}{1}  Rollback: {7}{1}  Profile: {8}" -f $g.Name,$nl,$g.Engine,$pr.Networking,$pr.Multiplayer,$pr.Compatibility,$pr.InstallationRequirements,$pr.Rollback,$pr.ProfileStatus)
    }
    if(-not $lines.Count){return "No games added yet. Use Scan Steam Library or Add Game to get started."}
    return ($lines -join ($nl+$nl))
}

# Main application window and global visual frame.
$form=New-Object Windows.Forms.Form
$form.Text="$AppName $Version";$form.Size=New-Object Drawing.Size(1460,900);$form.MinimumSize=New-Object Drawing.Size(1360,760);$form.WindowState=[Windows.Forms.FormWindowState]::Maximized
$form.StartPosition="CenterScreen";$form.BackColor=$script:Ui.Bg;$form.ForeColor=$script:Ui.Text
$form.Font=$script:Fonts.Body;$form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::Dpi;$form.KeyPreview=$true

$top=New-UiPanel $form 0 0 1440 76 $script:Ui.Bg
$top.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$mark=New-UiPanel $top 28 19 38 38 $script:Ui.Blue
$mark.Controls.Add((New-UiLabel "CG" (New-Object Drawing.Font("Segoe UI",11,[Drawing.FontStyle]::Bold)) ([Drawing.Color]::White) 4 8 32 22))
$top.Controls.Add((New-UiLabel "COMMUNITY GAME HUB" $script:Fonts.Brand $script:Ui.Text 78 20 350 34))
$top.Controls.Add((New-UiLabel "YOUR GAMES. YOUR NETWORK. YOUR HUB." $script:Fonts.Tiny $script:Ui.Muted 80 51 400 17))
$profileDot=New-UiPanel $top 470 23 30 30 $script:Ui.Surface3
$profileDot.Controls.Add((New-UiLabel "H" $script:Fonts.Card $script:Ui.Text 8 5 16 20))
$top.Controls.Add((New-UiLabel "PLAYER PROFILE" $script:Fonts.Small $script:Ui.Text 510 28 150 22))
$top.Controls.Add((New-UiLabel "COMMUNITY BUILD  •  STABLE CHANNEL" $script:Fonts.Tiny $script:Ui.Muted 665 31 300 20))

$script:NavButtons=@{}
$nav=@(
    @{Key="Home";Text="HOME";X=850;W=76},
    @{Key="Library";Text="LIBRARY";X=930;W=86},
    @{Key="Compatibility";Text="COMPATIBILITY";X=1020;W=126},
    @{Key="Integration";Text="INTEGRATION";X=1150;W=112},
    @{Key="Settings";Text="SETTINGS";X=1266;W=96}
)
foreach($item in $nav){
    $b=New-Object Windows.Forms.Button
    $b.Text=$item.Text;$b.Location=New-Object Drawing.Point($item.X,19);$b.Size=New-Object Drawing.Size($item.W,38)
    $b.FlatStyle="Flat";$b.FlatAppearance.BorderSize=0;$b.BackColor=$script:Ui.Bg;$b.ForeColor=$script:Ui.Muted
    $b.Font=New-Object Drawing.Font("Segoe UI Semibold",8.5,[Drawing.FontStyle]::Bold);$b.Cursor=[Windows.Forms.Cursors]::Hand
    $key=$item.Key;$b.Add_Click({Set-Page $key}.GetNewClosure());$top.Controls.Add($b);$script:NavButtons[$key]=$b
}
$topBorder=New-Object Windows.Forms.Panel
$topBorder.Location='0,74';$topBorder.Size='1440,2';$topBorder.BackColor=$script:Ui.Line
$topBorder.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$top.Controls.Add($topBorder)

$footer=New-UiPanel $form 0 820 1440 42 $script:Ui.Bg
$footer.Anchor=[Windows.Forms.AnchorStyles]::Bottom -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$footerLine=New-Object Windows.Forms.Panel;$footerLine.Location='0,0';$footerLine.Size='1440,1';$footerLine.BackColor=$script:Ui.Line
$footerLine.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$footer.Controls.Add($footerLine)
$footer.Controls.Add((New-UiPanel $footer 26 17 9 9 $script:Ui.Green))
$footer.Controls.Add((New-UiLabel "READY" $script:Fonts.Tiny $script:Ui.Green 43 12 60 18))
$script:FooterVersion=New-UiLabel "VERSION $Version" $script:Fonts.Tiny $script:Ui.Muted 120 12 110 18;$footer.Controls.Add($script:FooterVersion)
$script:FooterSteam=New-UiLabel "STEAM: SCANNING" $script:Fonts.Tiny $script:Ui.Muted 250 12 240 18;$footer.Controls.Add($script:FooterSteam)
$script:FooterUpdate=New-UiLabel "UPDATE: STABLE" $script:Fonts.Tiny $script:Ui.Muted 500 12 210 18;$footer.Controls.Add($script:FooterUpdate)
$status=New-UiLabel "Initializing launcher..." $script:Fonts.Tiny $script:Ui.Blue 735 12 670 18
$status.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$footer.Controls.Add($status)

$work=New-UiPanel $form 0 76 1440 744 $script:Ui.Bg
$work.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Bottom -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$script:Pages=@{}
function New-Page($name){
    $p=New-UiPanel $work 0 0 1440 744 $script:Ui.Bg
    $p.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Bottom -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
    $p.Visible=$false;$script:Pages[$name]=$p;return $p
}
function Add-PageHeading($parent,$eyebrow,$title,$description){
    $parent.Controls.Add((New-UiLabel $eyebrow $script:Fonts.Tiny $script:Ui.Blue 34 20 1000 18))
    $parent.Controls.Add((New-UiLabel $title $script:Fonts.Hero $script:Ui.Text 32 42 1100 55))
    $parent.Controls.Add((New-UiLabel $description $script:Fonts.Body $script:Ui.Muted 36 101 1200 26))
}

# HOME — prominent featured panel and simple quick actions.
$p=New-Page "Home"
$p.Controls.Add((New-UiLabel "GOOD TO SEE YOU AGAIN" $script:Fonts.Tiny $script:Ui.Blue 38 22 600 18))
$p.Controls.Add((New-UiLabel "Your game space." $script:Fonts.Hero $script:Ui.Text 34 43 720 58))
$p.Controls.Add((New-UiLabel "Everything you play, connected in one place." $script:Fonts.Body $script:Ui.Muted 38 103 800 26))
$hero=New-UiPanel $p 34 151 860 423 $script:Ui.Surface2 $true
[void](New-UiPanel $hero 0 0 5 423 $script:Ui.Blue)
$hero.Controls.Add((New-UiLabel "COMMUNITY GAME HUB  /  YOUR LIBRARY" $script:Fonts.Tiny $script:Ui.Blue 34 25 600 19))
$hero.Controls.Add((New-UiLabel "PLAY YOUR WAY." $script:Fonts.Hero $script:Ui.Text 34 61 700 62))
$hero.Controls.Add((New-UiLabel "One library for installed games, compatibility research and multiplayer integrations." $script:Fonts.Body $script:Ui.Muted 38 132 760 44))
$rule=New-Object Windows.Forms.Panel;$rule.Location='36,207';$rule.Size='760,1';$rule.BackColor=$script:Ui.Line;$hero.Controls.Add($rule)
$hero.Controls.Add((New-UiLabel "YOUR LIBRARY" $script:Fonts.Tiny $script:Ui.Muted 38 235 180 18))
$script:HomeGameCount=New-UiLabel "0" (New-Object Drawing.Font("Segoe UI Semibold",23,[Drawing.FontStyle]::Bold)) $script:Ui.Text 38 259 100 44;$hero.Controls.Add($script:HomeGameCount)
$hero.Controls.Add((New-UiLabel "GAMES DETECTED" $script:Fonts.Tiny $script:Ui.Muted 155 274 180 18))
$hero.Controls.Add((New-UiLabel "QUICK LAUNCH" $script:Fonts.Tiny $script:Ui.Muted 390 235 180 18))
$script:RecentGameLabel=New-UiLabel "No games added yet" $script:Fonts.Card $script:Ui.Text 390 259 360 30;$hero.Controls.Add($script:RecentGameLabel)
[void](New-UiButton $hero "OPEN LIBRARY" 38 337 164 44 $true {Set-Page "Library"})
[void](New-UiButton $hero "SCAN STEAM LIBRARY" 216 337 194 44 $false {Import-SteamGames})
[void](New-UiButton $hero "COMPATIBILITY CENTER" 424 337 210 44 $false {Set-Page "Compatibility"})

$card=New-UiPanel $p 916 151 488 128 $script:Ui.Surface $true
$card.Controls.Add((New-UiLabel "UPDATE STATUS" $script:Fonts.Tiny $script:Ui.Blue 22 16 250 18))
$card.Controls.Add((New-UiLabel "Stable channel" $script:Fonts.Section $script:Ui.Text 22 39 300 32))
$card.Controls.Add((New-UiLabel "Manifest checked on startup. SHA-256 verified before installation." $script:Fonts.Small $script:Ui.Muted 24 80 300 31))
[void](New-UiButton $card "CHECK NOW" 356 38 110 38 $false {Check-Updates})

$card=New-UiPanel $p 916 293 488 128 $script:Ui.Surface $true
$card.Controls.Add((New-UiLabel "INTEGRATION BRIDGE" $script:Fonts.Tiny $script:Ui.Blue 22 16 300 18))
$card.Controls.Add((New-UiLabel "Adapter workspace" $script:Fonts.Section $script:Ui.Text 22 39 330 32))
$card.Controls.Add((New-UiLabel "Inspect adapter contracts, supported hooks and verification status." $script:Fonts.Small $script:Ui.Muted 24 80 310 31))
[void](New-UiButton $card "EXPLORE" 356 38 110 38 $false {Set-Page "Integration"})

$card=New-UiPanel $p 916 435 488 139 $script:Ui.Surface $true
$card.Controls.Add((New-UiLabel "SYSTEM HEALTH" $script:Fonts.Tiny $script:Ui.Blue 22 16 250 18))
$card.Controls.Add((New-UiLabel "Launcher ready" $script:Fonts.Section $script:Ui.Text 22 39 330 32))
$card.Controls.Add((New-UiLabel "PowerShell 5.1+  •  Stable updates  •  Game files untouched" $script:Fonts.Small $script:Ui.Muted 24 80 430 28))
[void](New-UiButton $card "DIAGNOSTICS" 330 95 136 32 $false {Set-Page "Settings";$script:SettingsTabs.SelectedIndex=9})

$lower=New-UiPanel $p 34 584 1370 96 $script:Ui.Surface $true
$lower.Controls.Add((New-UiLabel "QUICK ACCESS" $script:Fonts.Tiny $script:Ui.Blue 22 12 230 18))
$lower.Controls.Add((New-UiLabel "Keep your games organized. Compatibility is only marked supported after verification." $script:Fonts.Body $script:Ui.Muted 22 36 950 26))
[void](New-UiButton $lower "ADD A GAME" 1020 27 150 42 $true {Add-Game})
[void](New-UiButton $lower "SETTINGS" 1184 27 150 42 $false {Set-Page "Settings"})

# LIBRARY.
$p=New-Page "Library"
Add-PageHeading $p "YOUR COLLECTION  /  INSTALLED GAMES" "Game library" "Scan Steam, add standalone games, and launch from one organized collection."
$script:GameCountLabel=New-UiLabel "0 GAMES IN LIBRARY" $script:Fonts.Tiny $script:Ui.Blue 40 144 320 19;$p.Controls.Add($script:GameCountLabel)
$search=New-Object Windows.Forms.TextBox;$search.Location='38,176';$search.Size='770,34'
$search.BackColor=$script:Ui.Surface;$search.ForeColor=$script:Ui.Text;$search.BorderStyle="FixedSingle";$search.Font=$script:Fonts.Body;$search.Text="Search your games..."
$p.Controls.Add($search)
$list=New-Object Windows.Forms.ListBox;$list.Location='38,220';$list.Size='770,420'
$list.BackColor=$script:Ui.Surface;$list.ForeColor=$script:Ui.Text;$list.BorderStyle="FixedSingle";$list.Font=$script:Fonts.Body;$list.IntegralHeight=$false
$p.Controls.Add($list)
$detail=New-UiPanel $p 830 176 574 464 $script:Ui.Surface $true
$detail.Controls.Add((New-UiLabel "SELECTED GAME" $script:Fonts.Tiny $script:Ui.Blue 22 17 260 18))
$details=New-Object Windows.Forms.TextBox;$details.Location='20,49';$details.Size='530,300';$details.Multiline=$true;$details.ReadOnly=$true;$details.ScrollBars="Vertical"
$details.BackColor=$script:Ui.Surface;$details.ForeColor=$script:Ui.Text;$details.BorderStyle="None";$details.Font=New-Object Drawing.Font("Consolas",9)
$detail.Controls.Add($details)
[void](New-UiButton $detail "LAUNCH SELECTED" 20 372 170 42 $true {Launch-SelectedGame})
[void](New-UiButton $detail "OPEN GAME FOLDER" 202 372 170 42 $false {$g=Selected-Game;if($g -and $g.Folder -and (Test-Path $g.Folder)){Start-Process explorer.exe $g.Folder}})
[void](New-UiButton $p "ADD GAME" 38 646 135 40 $false {Add-Game})
[void](New-UiButton $p "SCAN STEAM LIBRARY" 184 646 190 40 $true {Import-SteamGames})
[void](New-UiButton $p "REMOVE FROM HUB" 384 646 160 40 $false {
    $g=Selected-Game
    if($g){$script:Games=@($script:Games|Where-Object{$_.Name -ne $g.Name -or $_.SteamAppId -ne $g.SteamAppId});Save-Games;Refresh-List;$status.Text="Removed from Hub; installed game files were untouched."}
})
$script:SearchBox=$search
$search.Add_GotFocus({if($script:SearchBox.Text -eq "Search your games..."){$script:SearchBox.Clear()}})
$search.Add_TextChanged({
    if($script:SearchBox.Text -eq "Search your games..."){return}
    $q=$script:SearchBox.Text.Trim().ToLowerInvariant()
    $script:VisibleGames=@($script:Games | Where-Object {
        $t="$($_.Name)  |  $($_.Engine)  |  $($_.Adapter)"
        (-not $q) -or $t.ToLowerInvariant().Contains($q)
    })
    $list.BeginUpdate();$list.Items.Clear()
    foreach($g in $script:VisibleGames){[void]$list.Items.Add("$($g.Name)  |  $($g.Engine)  |  $($g.Adapter)")}
    $list.EndUpdate();if($list.Items.Count -gt 0){$list.SelectedIndex=0}else{$details.Clear()}
})
$list.Add_SelectedIndexChanged({Update-GameDetails})

# COMPATIBILITY.
$p=New-Page "Compatibility"
Add-PageHeading $p "GAME SUPPORT  /  EVIDENCE FIRST" "Compatibility center" "See what is detected, what is researched, and what has actually been validated."
$info=New-UiPanel $p 36 155 1368 82 $script:Ui.Surface2 $true
$info.Controls.Add((New-UiLabel "DETECTION IS NOT COMPATIBILITY" $script:Fonts.Card $script:Ui.Text 20 12 620 25))
$info.Controls.Add((New-UiLabel "Engine, multiplayer and rollback support are separate checks. Unknown data remains unverified." $script:Fonts.Small $script:Ui.Muted 22 44 1280 22))
$compat=New-Object Windows.Forms.TextBox;$compat.Location='36,252';$compat.Size='1368,360'
$compat.Multiline=$true;$compat.ReadOnly=$true;$compat.ScrollBars="Vertical";$compat.BackColor=$script:Ui.Surface;$compat.ForeColor=$script:Ui.Text;$compat.BorderStyle="FixedSingle";$compat.Font=New-Object Drawing.Font("Consolas",9)
$compat.Text="No scan performed yet. Select Scan Library to generate a local compatibility report.";$p.Controls.Add($compat)
[void](New-UiButton $p "SCAN LIBRARY" 36 632 160 42 $true {$compat.Text=Build-CompatibilityReport;$status.Text="Compatibility report refreshed. Unverified fields remain marked as such."})
[void](New-UiButton $p "OPEN PROFILES FOLDER" 210 632 190 42 $false {if(Test-Path $ProfilesFile){Start-Process explorer.exe (Split-Path $ProfilesFile -Parent)}})

# INTEGRATION / ROLLBACK.
$p=New-Page "Integration"
Add-PageHeading $p "UNIVERSAL GAME INTEGRATION BRIDGE" "Integration workspace" "A capability-based adapter system for Unity, Unreal and custom-engine titles."
$box=New-UiPanel $p 36 158 1368 205 $script:Ui.Surface2 $true
$box.Controls.Add((New-UiLabel "ADAPTER LIFECYCLE" $script:Fonts.Tiny $script:Ui.Blue 24 18 420 18))
$box.Controls.Add((New-UiLabel "Discover  →  Validate  →  Bind  →  Test  →  Enable" $script:Fonts.Section $script:Ui.Text 24 48 900 34))
$box.Controls.Add((New-UiLabel "Adapters declare supported game builds, architecture, input capture, state capture/restore, deterministic stepping, transport and cleanup capabilities. Rollback is enabled only after required hooks are tested." $script:Fonts.Body $script:Ui.Muted 26 98 1290 62))
$bridgeText=New-Object Windows.Forms.TextBox;$bridgeText.Location='36,382';$bridgeText.Size='1368,245'
$bridgeText.Multiline=$true;$bridgeText.ReadOnly=$true;$bridgeText.ScrollBars="Vertical";$bridgeText.BackColor=$script:Ui.Surface;$bridgeText.ForeColor=$script:Ui.Text;$bridgeText.BorderStyle="FixedSingle";$bridgeText.Font=New-Object Drawing.Font("Consolas",9)
$bridgeText.Text=@"
UNIVERSAL GAME INTEGRATION BRIDGE

NATIVE      Game exposes supported networking or state hooks.
SDK         Game integrates the shared Community Game Hub SDK.
PLUGIN      A documented plugin/mod interface exposes required hooks.
CUSTOM      A game-specific adapter is required.
UNSUPPORTED Required hooks cannot be accessed or validated safely.

Current repository status:
- Rushdown Revolt: discovery/architecture profile; preserve existing Steam P2P and in-game rollback.
- Unity and Unreal: engine detection only; this does not prove adapter support.
- Rollback runtime: reusable primitives and self-tests; no arbitrary game injection.
- This launcher does not modify game files.
"@
$p.Controls.Add($bridgeText)
[void](New-UiButton $p "OPEN ADAPTERS" 36 650 160 40 $false {$path=Join-Path $Base "Adapters";if(-not(Test-Path $path)){New-Item -ItemType Directory -Force -Path $path|Out-Null};Start-Process explorer.exe $path})
[void](New-UiButton $p "ROLLBACK SDK DETAILS" 210 650 190 40 $false {[Windows.Forms.MessageBox]::Show("The runtime provides frame timeline, input packet codec, prediction, bounded state history and checksums. Actual game rollback requires validated game-specific state capture, restore and deterministic stepping.","Rollback SDK")|Out-Null})

# SETTINGS with category tabs inspired by the supplied reference.
$p=New-Page "Settings"
Add-PageHeading $p "PREFERENCES  /  PERSONALIZE YOUR HUB" "Settings" "Keep controls grouped, clearly labeled and easy to find."
$script:SettingsTabs=New-Object Windows.Forms.TabControl;$script:SettingsTabs.Location='36,154';$script:SettingsTabs.Size='1368,535'
$script:SettingsTabs.Anchor=[Windows.Forms.AnchorStyles]::Top -bor [Windows.Forms.AnchorStyles]::Bottom -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$p.Controls.Add($script:SettingsTabs)
foreach($n in @("GENERAL","APPEARANCE","GAME LIBRARY","STEAM","MULTIPLAYER","ROLLBACK","CONTROLLERS","DOWNLOADS & UPDATES","NOTIFICATIONS","DIAGNOSTICS","ADVANCED")){
    $tp=New-Object Windows.Forms.TabPage;$tp.Text=$n;$tp.BackColor=$script:Ui.Surface;$tp.ForeColor=$script:Ui.Text;$script:SettingsTabs.TabPages.Add($tp)
}
$script:SettingsTabs.TabPages[0].Controls.Add((New-UiLabel "GENERAL PREFERENCES" $script:Fonts.Section $script:Ui.Text 24 22 500 32))
$script:SettingsTabs.TabPages[0].Controls.Add((New-UiLabel "Launcher language: system language (default)" $script:Fonts.Body $script:Ui.Muted 26 76 700 28))
$script:SettingsTabs.TabPages[1].Controls.Add((New-UiLabel "APPEARANCE" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[1].Controls.Add((New-UiLabel "Midnight graphite with electric-blue highlights is the current theme. More accent presets and motion controls will follow usability testing." $script:Fonts.Body $script:Ui.Muted 26 76 1120 48))
$script:SettingsTabs.TabPages[2].Controls.Add((New-UiLabel "GAME LIBRARY" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[2].Controls.Add((New-UiLabel "Installed games are discovered from Steam library manifests. Standalone games can be added from the Library page." $script:Fonts.Body $script:Ui.Muted 26 76 1120 44))
$steamTab=$script:SettingsTabs.TabPages[3]
$steamTab.Controls.Add((New-UiLabel "STEAM INTEGRATION" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$steamTab.Controls.Add((New-UiLabel "Scan Steam libraryfolders.vdf and appmanifest files on startup or on demand." $script:Fonts.Body $script:Ui.Muted 26 76 1120 34))
[void](New-UiButton $steamTab "SCAN STEAM NOW" 26 132 170 40 $true {Import-SteamGames})
$script:SettingsTabs.TabPages[4].Controls.Add((New-UiLabel "MULTIPLAYER" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[4].Controls.Add((New-UiLabel "Networking methods and multiplayer support are shown per game profile. Unknown values are never guessed." $script:Fonts.Body $script:Ui.Muted 26 76 1120 44))
$script:SettingsTabs.TabPages[5].Controls.Add((New-UiLabel "ROLLBACK" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[5].Controls.Add((New-UiLabel "Runtime primitives are built and self-tested. Actual game rollback requires a validated adapter and game-specific state hooks." $script:Fonts.Body $script:Ui.Muted 26 76 1120 44))
$script:SettingsTabs.TabPages[6].Controls.Add((New-UiLabel "CONTROLLERS" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[6].Controls.Add((New-UiLabel "Controller mappings are planned. This build does not intercept or rewrite game input." $script:Fonts.Body $script:Ui.Muted 26 76 1120 44))
$updateTab=$script:SettingsTabs.TabPages[7]
$updateTab.Controls.Add((New-UiLabel "DOWNLOADS & UPDATES" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$updateTab.Controls.Add((New-UiLabel "Production update manifest URL (HTTPS)" $script:Fonts.Card $script:Ui.Text 26 76 500 26))
$url=New-Object Windows.Forms.TextBox;$url.Location='26,108';$url.Size='1060,30';$url.BackColor=$script:Ui.Surface2;$url.ForeColor=$script:Ui.Text;$url.BorderStyle="FixedSingle"
$url.Text=(Read-Json $SettingsFile ([pscustomobject]@{ManifestUrl="https://bighazi.github.io/rift-link-updates/manifest.json"})).ManifestUrl
if([string]::IsNullOrWhiteSpace($url.Text)){$url.Text="https://bighazi.github.io/rift-link-updates/manifest.json"}
$updateTab.Controls.Add($url)
[void](New-UiButton $updateTab "SAVE UPDATE SETTINGS" 26 158 190 40 $true {$o=[pscustomobject]@{ManifestUrl=$url.Text.Trim()};$o|ConvertTo-Json|Set-Content -Encoding UTF8 $SettingsFile;$status.Text="Update settings saved."})
[void](New-UiButton $updateTab "CHECK FOR UPDATES" 230 158 180 40 $false {Check-Updates})
$script:SettingsTabs.TabPages[8].Controls.Add((New-UiLabel "NOTIFICATIONS" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[8].Controls.Add((New-UiLabel "Update and scan status currently appears in the launcher status strip and progress panel." $script:Fonts.Body $script:Ui.Muted 26 76 1120 44))
$diag=$script:SettingsTabs.TabPages[9]
$diag.Controls.Add((New-UiLabel "DIAGNOSTICS" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$diag.Controls.Add((New-UiLabel "Local compatibility reports are available on the Compatibility page. Expanded diagnostic export is planned for a later stage." $script:Fonts.Body $script:Ui.Muted 26 76 1120 48))
[void](New-UiButton $diag "OPEN COMPATIBILITY CENTER" 26 145 220 40 $true {Set-Page "Compatibility"})
$script:SettingsTabs.TabPages[10].Controls.Add((New-UiLabel "ADVANCED" $script:Fonts.Section $script:Ui.Text 24 22 400 32))
$script:SettingsTabs.TabPages[10].Controls.Add((New-UiLabel "Settings and game library are stored under LocalAppData. Installed game files are not modified." $script:Fonts.Body $script:Ui.Muted 26 76 1120 44))

# Update progress panel is an overlay; updater callbacks continue to work.
$progressPanel=New-UiPanel $form 205 690 1030 112 $script:Ui.Surface3 $true
$progressPanel.Anchor=[Windows.Forms.AnchorStyles]::Bottom -bor [Windows.Forms.AnchorStyles]::Left -bor [Windows.Forms.AnchorStyles]::Right
$progressPanel.Visible=$false
$downloadStatus=New-UiLabel "Ready to download" $script:Fonts.Body $script:Ui.Text 16 10 760 24;$progressPanel.Controls.Add($downloadStatus)
$downloadProgress=New-Object Windows.Forms.ProgressBar;$downloadProgress.Location='16,40';$downloadProgress.Size='790,18';$downloadProgress.Minimum=0;$downloadProgress.Maximum=100;$progressPanel.Controls.Add($downloadProgress)
$downloadPercent=New-UiLabel "0%" $script:Fonts.Small $script:Ui.Text 818 38 60 22;$progressPanel.Controls.Add($downloadPercent)
$downloadMetrics=New-UiLabel "0 MB / 0 MB    •    -- MB/s    •    ETA --:--" $script:Fonts.Tiny $script:Ui.Muted 16 70 700 20;$progressPanel.Controls.Add($downloadMetrics)
$cancelButton=New-Object Windows.Forms.Button;$cancelButton.Text="CANCEL";$cancelButton.Location='820,66';$cancelButton.Size='190,32'
$cancelButton.FlatStyle="Flat";$cancelButton.BackColor=$script:Ui.Surface;$cancelButton.ForeColor=$script:Ui.Text;$cancelButton.Enabled=$false;$progressPanel.Controls.Add($cancelButton)
$cancelButton.Add_Click({
    if($script:DownloadClient -and $script:DownloadClient.IsBusy){
        $script:DownloadCancelled=$true;$script:DownloadClient.CancelAsync()
        $downloadStatus.Text="Cancelling download...";$cancelButton.Enabled=$false
    }
})

$form.Add_KeyDown({if($_.KeyCode -eq [Windows.Forms.Keys]::Escape -and $script:CurrentPage -ne "Home"){Set-Page "Home"}})
Refresh-List
Set-Page "Home"
$form.Add_Shown({
    try{
        $roots=@(Get-SteamRoots)
        if($roots.Count -gt 0){
            $script:FooterSteam.Text="STEAM: CONNECTED"
            Import-SteamGames
            $status.Text="Steam scan complete. $($script:Games.Count) games in your library."
        }else{
            $script:FooterSteam.Text="STEAM: NOT DETECTED"
            $status.Text="Ready. Connect Steam or add a standalone game."
        }
    }catch{
        $script:FooterSteam.Text="STEAM: SCAN UNAVAILABLE"
        $status.Text="Steam scan unavailable: $($_.Exception.Message)"
    }
    try{
        Check-Updates;$script:FooterUpdate.Text="UPDATE: CHECKED"
    }catch{
        $script:FooterUpdate.Text="UPDATE: CHECK FAILED"
        $status.Text="Update check unavailable: $($_.Exception.Message)"
    }
})
[void]$form.ShowDialog()
