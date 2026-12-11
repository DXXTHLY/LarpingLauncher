Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
try {
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class LlDwm { [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s); }
"@
} catch {}

$ProcPath = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$IsExe    = ([IO.Path]::GetFileNameWithoutExtension($ProcPath) -notmatch '^(powershell|pwsh)(_ise)?$')
$Self     = $MyInvocation.MyCommand.Path
if ($IsExe -or -not $Self) { $Self = $ProcPath }
$Root    = Split-Path -Parent $Self
$Bin     = Join-Path $Root 'bin'
$Options = Join-Path $Root 'options.ini'
$GameDir = Join-Path $Root 'game-dir.txt'
$Pipes   = Join-Path $Root 'cache\pipelines'
$Saved   = Join-Path $Root 'launcher-settings.json'
$Icon    = Join-Path $Root 'LarpingLauncher.ico'
$Ps      = 'powershell.exe'

# ---------- palette ----------
function C($hex) { [Drawing.ColorTranslator]::FromHtml($hex) }
$Side = C '#090c0a'; $Main = C '#111513'; $Card = C '#1a201d'; $Line = C '#26302b'
$SegBg = C '#0c100e'; $SegHover = C '#222b26'; $ToggleOff = C '#37403b'
$Text = C '#eef3ef'; $Dim = C '#8a958f'
$Accent = C '#228b22'; $AccentHover = C '#2fa32f'; $OnAccent = C '#f4fff6'
$Good = C '#7bd88f'; $Warn = C '#ffb454'; $Bad = C '#ff6b6b'

# ---------- config helpers ----------
function Get-Ini($key, $default) {
    if (-not (Test-Path $Options)) { return $default }
    $m = Select-String -Path $Options -Pattern "^\s*$key\s*=\s*(.+?)\s*$" | Select-Object -First 1
    if ($m) { return $m.Matches[0].Groups[1].Value } else { return $default }
}
function Set-Ini($key, $value) {
    $lines = @(); if (Test-Path $Options) { $lines = Get-Content $Options }
    $found = $false
    $lines = $lines | ForEach-Object { if ($_ -match "^\s*$key\s*=") { $found = $true; "$key = $value" } else { $_ } }
    if (-not $found) { $lines += "$key = $value" }
    Set-Content -Path $Options -Value $lines -Encoding ASCII
}
function Run-Window($script, $extra) {
    Start-Process $Ps -ArgumentList "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$script`" $extra" -WorkingDirectory $Root
}
function Get-Gpu {
    try {
        $o = & nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null
        if ($o) { $p = ($o | Select-Object -First 1).Split(','); return @{ Name = $p[0].Trim(); Mb = [int]($p[1].Trim()) } }
    } catch {}
    return $null
}
function Get-HagsOn {
    try { return ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -ErrorAction Stop).HwSchMode -eq 2) } catch { return $false }
}

# helper that runs beside the game (priority + restore power plan)
$HelperPath = Join-Path $env:TEMP 'larp-helper.ps1'
@'
param([int]$Prio, [string]$Guid)
$p = $null
for ($i = 0; $i -lt 900 -and -not $p; $i++) {
    $p = Get-Process -Name larp -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $p) { Start-Sleep -Seconds 1 }
}
if ($p) { if ($Prio) { try { $p.PriorityClass = 'High' } catch {} }; $p.WaitForExit() }
if ($Guid) { powercfg /setactive $Guid | Out-Null }
'@ | Set-Content -Path $HelperPath -Encoding ASCII

# ---------- UI building blocks ----------
function Set-Round($c, $r) {
    $w = $c.Width; $h = $c.Height; $d = $r * 2
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $p.AddArc(0, 0, $d, $d, 180, 90); $p.AddArc($w - $d, 0, $d, $d, 270, 90)
    $p.AddArc($w - $d, $h - $d, $d, $d, 0, 90); $p.AddArc(0, $h - $d, $d, $d, 90, 90)
    $p.CloseFigure(); $c.Region = New-Object Drawing.Region($p)
}
function New-Panel($parent, $x, $y, $w, $h, $color) {
    $p = New-Object Windows.Forms.Panel
    $p.Location = New-Object Drawing.Point($x, $y); $p.Size = New-Object Drawing.Size($w, $h); $p.BackColor = $color
    $parent.Controls.Add($p); return $p
}
function New-Text($parent, $text, $x, $y, $size, $color, $bold = $false, $w = 0, $h = 0, $italic = $false) {
    $l = New-Object Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object Drawing.Point($x, $y)
    $st = [Drawing.FontStyle]::Regular
    if ($bold) { $st = $st -bor [Drawing.FontStyle]::Bold }
    if ($italic) { $st = $st -bor [Drawing.FontStyle]::Italic }
    $l.Font = New-Object Drawing.Font('Segoe UI', $size, $st)
    $l.ForeColor = $color; $l.BackColor = [Drawing.Color]::Transparent
    if ($w -gt 0) { $l.AutoSize = $false; $l.Size = New-Object Drawing.Size($w, $h) } else { $l.AutoSize = $true }
    $parent.Controls.Add($l); return $l
}
function New-Section($parent, $text, $y) { [void](New-Text $parent $text 40 $y 8.5 $Dim $true) }
function New-Row($parent, $y, $title, $desc, $descW = 340) {
    [void](New-Panel $parent 40 $y 660 1 $Line)
    [void](New-Text $parent $title 40 ($y + 8) 10.5 $Text $true)
    [void](New-Text $parent $desc 40 ($y + 31) 9 $Dim $false $descW 18)
}
function Set-SegValue($seg, $val) {
    $seg.Tag.Value = "$val"
    foreach ($b in $seg.Tag.Buttons) {
        $sel = ($b.Text -eq "$val"); $b.Tag.Sel = $sel
        if ($sel) { $b.BackColor = $Accent; $b.ForeColor = $OnAccent } else { $b.BackColor = $SegBg; $b.ForeColor = $Dim }
    }
}
function New-Segment($parent, $items, $value, $right, $y) {
    $font = New-Object Drawing.Font('Segoe UI', 9.5, [Drawing.FontStyle]::Bold)
    $widths = @(); $total = 6
    foreach ($i in $items) {
        $w = [Math]::Max(52, [Windows.Forms.TextRenderer]::MeasureText("$i", $font).Width + 26)
        $widths += $w; $total += $w + 2
    }
    $seg = New-Panel $parent ($right - $total) ($y + 8) $total 38 $SegBg
    $seg.Tag = @{ Value = "$value"; Buttons = (New-Object System.Collections.ArrayList) }
    $x = 4
    for ($k = 0; $k -lt $items.Count; $k++) {
        $b = New-Object Windows.Forms.Button
        $b.Text = "$($items[$k])"; $b.Location = New-Object Drawing.Point($x, 4); $b.Size = New-Object Drawing.Size($widths[$k], 30)
        $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.TabStop = $false; $b.Font = $font; $b.Cursor = 'Hand'
        $b.Tag = @{ Seg = $seg; Sel = $false }
        $b.Add_Click({ param($s, $e) Set-SegValue $s.Tag.Seg $s.Text; Save-All })
        $b.Add_MouseEnter({ param($s, $e) if (-not $s.Tag.Sel) { $s.BackColor = $SegHover; $s.ForeColor = $Text } })
        $b.Add_MouseLeave({ param($s, $e) if (-not $s.Tag.Sel) { $s.BackColor = $SegBg; $s.ForeColor = $Dim } })
        $seg.Controls.Add($b); Set-Round $b 7; [void]$seg.Tag.Buttons.Add($b)
        $x += $widths[$k] + 2
    }
    Set-Round $seg 9; Set-SegValue $seg $value
    return $seg
}
function Set-Toggle($t, $v) { $t.Tag.On = [bool]$v; $t.Invalidate() }
function New-Toggle($parent, $right, $y, $on) {
    $p = New-Panel $parent ($right - 46) ($y + 15) 46 24 $Main
    $p.Tag = @{ On = [bool]$on }; $p.Cursor = 'Hand'
    [Windows.Forms.Panel].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance,NonPublic').SetValue($p, $true)
    $p.Add_Paint({
        param($s, $e)
        $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
        $col = if ($s.Tag.On) { $Accent } else { $ToggleOff }
        $gp = New-Object Drawing.Drawing2D.GraphicsPath
        $gp.AddArc(0, 0, 24, 23, 90, 180); $gp.AddArc(22, 0, 24, 23, 270, 180); $gp.CloseFigure()
        $g.FillPath((New-Object Drawing.SolidBrush($col)), $gp)
        $kx = if ($s.Tag.On) { 25 } else { 3 }
        $g.FillEllipse((New-Object Drawing.SolidBrush($Text)), $kx, 3, 17, 17)
    })
    $p.Add_Click({ param($s, $e) $s.Tag.On = -not $s.Tag.On; $s.Invalidate(); Save-All })
    return $p
}
function New-Action($parent, $label, $right, $y, $w, $click, $primary = $false) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $label; $b.Size = New-Object Drawing.Size($w, 36); $b.Location = New-Object Drawing.Point(($right - $w), ($y + 9))
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.TabStop = $false; $b.Cursor = 'Hand'
    $b.Font = New-Object Drawing.Font('Segoe UI', 9.5, [Drawing.FontStyle]::Bold)
    if ($primary) { $b.BackColor = $Accent; $b.ForeColor = $OnAccent; $b.Tag = @{ N = $Accent; H = $AccentHover } }
    else { $b.BackColor = $Card; $b.ForeColor = $Text; $b.Tag = @{ N = $Card; H = $SegHover } }
    $b.Add_MouseEnter({ param($s, $e) if ($s.Enabled) { $s.BackColor = $s.Tag.H } })
    $b.Add_MouseLeave({ param($s, $e) if ($s.Enabled) { $s.BackColor = $s.Tag.N } })
    $b.Add_Click($click)
    $parent.Controls.Add($b); Set-Round $b 8; return $b
}

# ---------- form ----------
$gpu = Get-Gpu
$ver = ''; $bt = Join-Path $Root 'BUILD.txt'
if (Test-Path $bt) { $ver = (Get-Content $bt -TotalCount 1).Trim() }

$f = New-Object Windows.Forms.Form
$f.Text = 'LarpingLauncher'; $f.ClientSize = New-Object Drawing.Size(940, 600)
$f.StartPosition = 'CenterScreen'; $f.FormBorderStyle = 'FixedSingle'; $f.MaximizeBox = $false
$f.BackColor = $Side; $f.ForeColor = $Text; $f.Font = New-Object Drawing.Font('Segoe UI', 10)
if (Test-Path $Icon) { try { $f.Icon = New-Object Drawing.Icon($Icon) } catch {} }
elseif ($IsExe) { try { $f.Icon = [Drawing.Icon]::ExtractAssociatedIcon($Self) } catch {} }
try { [Windows.Forms.Form].GetProperty('DoubleBuffered', [Reflection.BindingFlags]'Instance,NonPublic').SetValue($f, $true) } catch {}
$f.Add_HandleCreated({
    try {
        $v = 1; [void][LlDwm]::DwmSetWindowAttribute($f.Handle, 20, [ref]$v, 4); [void][LlDwm]::DwmSetWindowAttribute($f.Handle, 19, [ref]$v, 4)
        $c = 0x0A0C09; [void][LlDwm]::DwmSetWindowAttribute($f.Handle, 35, [ref]$c, 4)
    } catch {}
})

# ----- sidebar -----
$sidebar = New-Panel $f 0 0 200 600 $Side
[void](New-Text $sidebar 'LARPING' 18 20 22 $Text $true 0 0 $true)
$pill = New-Panel $sidebar 20 62 84 20 $Accent
$pillText = New-Object Windows.Forms.Label
$pillText.Text = 'LAUNCHER'; $pillText.Dock = 'Fill'; $pillText.TextAlign = 'MiddleCenter'
$pillText.Font = New-Object Drawing.Font('Segoe UI', 7.5, [Drawing.FontStyle]::Bold)
$pillText.ForeColor = $OnAccent; $pillText.BackColor = $Accent
$pill.Controls.Add($pillText); Set-Round $pill 6

$pages = @{}; $navBtns = @{}
$navBar = New-Panel $sidebar 0 0 3 22 $Accent
function Show-Page($name) {
    foreach ($k in $pages.Keys) { $pages[$k].Visible = ($k -eq $name) }
    foreach ($k in $navBtns.Keys) {
        $b = $navBtns[$k]
        if ($k -eq $name) { $b.BackColor = $Card; $b.ForeColor = $Text; $navBar.Top = $b.Top + 11; $navBar.BringToFront() }
        else { $b.BackColor = $Side; $b.ForeColor = $Dim }
    }
}
$ny = 120
foreach ($n in 'Play', 'PC Setup', 'Tools') {
    $b = New-Object Windows.Forms.Button
    $b.Text = "      $n"; $b.TextAlign = 'MiddleLeft'; $b.Location = New-Object Drawing.Point(12, $ny); $b.Size = New-Object Drawing.Size(176, 44)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.TabStop = $false; $b.Cursor = 'Hand'
    $b.Font = New-Object Drawing.Font('Segoe UI', 10.5, [Drawing.FontStyle]::Bold)
    $b.Tag = $n
    $b.Add_Click({ param($s, $e) Show-Page $s.Tag })
    $sidebar.Controls.Add($b); Set-Round $b 9; $navBtns[$n] = $b; $ny += 50
}
$gc = New-Panel $sidebar 12 470 176 112 $Card
[void](New-Text $gc 'YOUR GPU' 12 10 7.5 $Accent $true)
$gname = if ($gpu) { $gpu.Name -replace '^NVIDIA GeForce ', '' } else { 'Not detected' }
[void](New-Text $gc $gname 12 28 10 $Text $true 152 22)
$gvram = if ($gpu) { "$([math]::Round($gpu.Mb / 1024, 1)) GB VRAM" } else { 'nvidia-smi not found' }
[void](New-Text $gc $gvram 12 52 9 $Dim $false 152 18)
$heapAuto = if ($gpu -and $gpu.Mb -gt 10600) { '2048' } else { '1024' }
[void](New-Text $gc "Suggested shader heap: $heapAuto MB" 12 78 8 $Dim $false 156 28)
Set-Round $gc 10

# ----- pages -----
foreach ($n in 'Play', 'PC Setup', 'Tools') {
    $pg = New-Panel $f 200 0 740 600 $Main; $pg.Visible = $false; $pages[$n] = $pg
}
$R = 700   # right edge of controls inside a page

# ===== PLAY =====
$pp = $pages['Play']
$lblTitle = New-Text $pp 'Ready to play' 40 30 26 $Text $true
$lblSub = New-Text $pp '' 42 80 9.5 $Dim $false 660 20
[void](New-Action $pp 'Reset settings' $R 22 140 {
    $ans = [Windows.Forms.MessageBox]::Show('Reset all launcher settings to their defaults?', 'Reset settings', 'YesNo', 'Question')
    if ($ans -eq 'Yes') { Reset-Settings }
})
New-Section $pp 'QUICK SETTINGS' 118
$y = 142
New-Row $pp $y 'Console profile' 'Which Xbox the game runs as. Series S asks less of the GPU.'
$segProf = New-Segment $pp @('Series S', 'Series X') 'Series S' $R $y
$y += 54
New-Row $pp $y 'Frame rate target' 'Highest frame rate the game aims for.'
$segFps = New-Segment $pp @('30', '40', '60') '60' $R $y
$y += 54
New-Row $pp $y 'VRAM budget (MB)' 'Lower only if the VRAM row in F9 fills up.' 300
$vramVal = Get-Ini 'stream_budget' 'default'
$vramItems = @('default', '2000', '3000', '4000', '5000'); if ($vramItems -notcontains $vramVal) { $vramItems += $vramVal }
$segVram = New-Segment $pp $vramItems $vramVal $R $y
$y += 54
New-Row $pp $y 'Quick presets' 'One click sets profile, frame rate, VRAM and tweaks.'
$px = $R
foreach ($pr in @(@('Quality', 1), @('Balanced', 2), @('Max FPS', 3))) {
    $btn = New-Action $pp $pr[0] $px $y 96 { param($s, $e) Apply-Preset $s.Text }
    $px -= 104
}
[void](New-Panel $pp 40 ($y + 54) 660 1 $Line)

$chipExe = New-Text $pp '' 40 400 9.5 $Text $true
$chipGame = New-Text $pp '' 215 400 9.5 $Text $true
$chipCache = New-Text $pp '' 400 400 9.5 $Text $true
$script:play = New-Action $pp 'PLAY' $R 428 660 {
    if ($tgKill.Tag.On) {
        $ans = [Windows.Forms.MessageBox]::Show('This will close browsers, Discord and Spotify. Continue?', 'Close apps', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
        'chrome', 'msedge', 'firefox', 'discord', 'spotify' | ForEach-Object { Stop-Process -Name $_ -Force -ErrorAction SilentlyContinue }
    }
    Set-Ini 'frame_rate' $segFps.Tag.Value
    Set-Ini 'stream_budget' $segVram.Tag.Value
    Save-Settings
    $oldGuid = ''
    if ($tgPower.Tag.On) {
        $cur = (powercfg /getactivescheme) -join ' '
        if ($cur -match '([0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12})') { $oldGuid = $Matches[1] }
        powercfg /setactive SCHEME_MIN | Out-Null
    }
    if ($tgGame.Tag.On) {
        try {
            $k = 'HKCU:\Software\Microsoft\GameBar'
            if (-not (Test-Path $k)) { New-Item $k -Force | Out-Null }
            Set-ItemProperty $k -Name AutoGameModeEnabled -Value 1 -Type DWord
            Set-ItemProperty $k -Name AllowAutoGameMode -Value 1 -Type DWord
        } catch {}
    }
    $flag = if ($segProf.Tag.Value -eq 'Series S') { '-SeriesS' } else { '' }
    $launch = Join-Path $Bin 'launch.ps1'
    if (-not (Test-Path $launch)) { [void][Windows.Forms.MessageBox]::Show('bin\launch.ps1 not found.'); return }
    Run-Window $launch $flag
    if ($tgPrio.Tag.On -or $oldGuid) {
        $prio = if ($tgPrio.Tag.On) { 1 } else { 0 }
        Start-Process $Ps -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$HelperPath`" -Prio $prio -Guid `"$oldGuid`""
    }
    $f.Close()
} $true
$script:play.Height = 64; $script:play.Top = 428; $script:play.Font = New-Object Drawing.Font('Segoe UI', 18, [Drawing.FontStyle]::Bold); Set-Round $script:play 12
[void](New-Text $pp 'In game:  F9 performance panel   |   F10 upscaler (DLSS / FSR), frame generation, Reflex' 40 512 8.5 $Dim)

# ===== PC SETUP =====
$pgSetup = $pages['PC Setup']
[void](New-Text $pgSetup 'PC Setup' 40 30 26 $Text $true)
[void](New-Text $pgSetup 'One-time fixes and tweaks for smoother, more stable play.' 42 80 9.5 $Dim)
New-Section $pgSetup 'NVIDIA CRASH FIX' 118
$y = 142
New-Row $pgSetup $y 'Shader heap (MB)' '8-10 GB cards: 1024.  12 GB+ cards: 2048.'
$segHeap = New-Segment $pgSetup @('1024', '2048') $heapAuto $R $y
$y += 54
New-Row $pgSetup $y 'Apply and verify' 'Needs admin. Look for "Shader heap set", then restart the game.' 380
[void](New-Action $pgSetup 'Apply fix' $R $y 110 {
    $exe = Join-Path $Bin 'larp.exe'; $mb = $segHeap.Tag.Value
    $cmd = "Set-Location '$Root'; & '$exe' nv-profile --mb $mb; Write-Host ''; Read-Host 'Look for: Shader heap set. Restart the game. Press Enter'"
    Start-Process $Ps -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`""
} $true)
[void](New-Action $pgSetup 'Check' ($R - 120) $y 90 {
    $exe = Join-Path $Bin 'larp.exe'
    Start-Process $Ps -ArgumentList "-NoProfile -NoExit -Command `"Set-Location '$Root'; & '$exe' nv-profile`""
})
[void](New-Panel $pgSetup 40 ($y + 54) 660 1 $Line)
New-Section $pgSetup 'WHILE YOU PLAY  (applied when you press Play)' 286
$y = 310
New-Row $pgSetup $y 'High Performance power plan' 'Switched on during play, restored afterwards.'
$tgPower = New-Toggle $pgSetup $R $y $true
$y += 54
New-Row $pgSetup $y 'High CPU priority' 'Gives the game scheduling priority over background tasks.'
$tgPrio = New-Toggle $pgSetup $R $y $true
$y += 54
New-Row $pgSetup $y 'Windows Game Mode' 'Makes sure Game Mode is switched on.'
$tgGame = New-Toggle $pgSetup $R $y $true
$y += 54
New-Row $pgSetup $y 'Close background apps' 'Closes browsers, Discord and Spotify first. Save your work.'
$tgKill = New-Toggle $pgSetup $R $y $false
[void](New-Panel $pgSetup 40 ($y + 54) 660 1 $Line)

# ===== TOOLS =====
$tp = $pages['Tools']
[void](New-Text $tp 'Tools' 40 30 26 $Text $true)
[void](New-Text $tp 'Setup, maintenance and shortcuts.' 42 80 9.5 $Dim)
$hagsLabel = if (Get-HagsOn) { 'Turn off' } else { 'Turn on' }
$tools = @(
    @('Game folder', 'Choose the folder that contains the game files.', 'Pick folder', { Run-Window (Join-Path $Bin 'configure.ps1') '' }),
    @('Defender exclusion', 'Optional. Speeds up the first shader build.', 'Open', {
        $bat = Join-Path $Root '2b-Optional-Defender-Exclusion-RunAsAdmin.bat'
        if (Test-Path $bat) { Start-Process $bat -Verb RunAs } }),
    @('GPU scheduling', 'Windows hardware-accelerated scheduling. Reboot needed.', $hagsLabel, {
        $val = if (Get-HagsOn) { 1 } else { 2 }
        $cmd = "Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -Value $val -Type DWord; Write-Host 'Done. REBOOT to apply.'; Read-Host 'Press Enter'"
        Start-Process $Ps -Verb RunAs -ArgumentList "-NoProfile -Command `"$cmd`""
        [void][Windows.Forms.MessageBox]::Show('Changed. Restart Windows for it to take effect. Click again later to undo.', 'GPU scheduling') }),
    @('Controls', 'Open controls.ini (created from the example if missing).', 'Edit', {
        $c = Join-Path $Root 'controls.ini'
        if (-not (Test-Path $c)) {
            $ex = Join-Path $Root 'controls.example.ini'
            if (-not (Test-Path $ex)) { $ex = Join-Path $Root 'controls_example.ini' }
            if (Test-Path $ex) { Copy-Item $ex $c }
        }
        if (Test-Path $c) { Start-Process notepad.exe $c } }),
    @('Update from old folder', 'Bring saves, settings and cache into this version.', 'Run', { Run-Window (Join-Path $Bin 'update-from-old-folder.ps1') '' }),
    @('Logs', 'Create a ZIP of logs for a bug report.', 'Zip logs', {
        Start-Process $Ps -ArgumentList "-NoProfile -NoExit -Command `"Set-Location '$Root'; & '$(Join-Path $Bin 'larp.exe')' zip-logs`"" }),
    @('Shader cache', 'Open the cache folder. Do not delete it or data\ (saves).', 'Open', {
        $c = Join-Path $Root 'cache'; if (Test-Path $c) { Start-Process explorer.exe $c } }),
    @('Shortcut', 'Add LarpingLauncher to your Desktop and Start menu.', 'Create', {
        try {
            $ws = New-Object -ComObject WScript.Shell
            foreach ($dir in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
                $lnk = $ws.CreateShortcut((Join-Path $dir 'LarpingLauncher.lnk'))
                $exe = if ($IsExe) { $Self } else { Join-Path $Root 'LarpingLauncher.exe' }
                if (Test-Path $exe) { $lnk.TargetPath = $exe; $lnk.IconLocation = $exe }
                else {
                    $lnk.TargetPath = "$PSHOME\powershell.exe"
                    $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Self`""
                    if (Test-Path $Icon) { $lnk.IconLocation = $Icon }
                }
                $lnk.WorkingDirectory = $Root
                $lnk.Description = 'LarpingLauncher'; $lnk.Save()
            }
            [void][Windows.Forms.MessageBox]::Show("Shortcut created on your Desktop and in the Start menu.`n`nTo pin it to the taskbar: right-click it (Windows 11: 'Show more options') and choose 'Pin to taskbar'.", 'LarpingLauncher')
        } catch { [void][Windows.Forms.MessageBox]::Show("Couldn't create the shortcut: $($_.Exception.Message)") } })
)
$y = 120
foreach ($t in $tools) {
    New-Row $tp $y $t[0] $t[1] 440
    [void](New-Action $tp $t[2] $R $y 120 $t[3] ($t[0] -eq 'Shortcut'))
    $y += 54
}
[void](New-Panel $tp 40 $y 660 1 $Line)

# ---------- presets / persistence ----------
function Apply-Preset($name) {
    switch ($name) {
        'Max FPS'  { Set-SegValue $segProf 'Series S'; Set-SegValue $segFps '60'; Set-SegValue $segVram '3000'
                     Set-Toggle $tgPower $true; Set-Toggle $tgPrio $true; Set-Toggle $tgGame $true; Set-Toggle $tgKill $false }
        'Balanced' { Set-SegValue $segProf 'Series S'; Set-SegValue $segFps '60'; Set-SegValue $segVram 'default'
                     Set-Toggle $tgPower $true; Set-Toggle $tgPrio $true; Set-Toggle $tgGame $false; Set-Toggle $tgKill $false }
        'Quality'  { Set-SegValue $segProf 'Series X'; Set-SegValue $segFps '30'; Set-SegValue $segVram 'default'
                     Set-Toggle $tgPower $false; Set-Toggle $tgPrio $false; Set-Toggle $tgGame $false; Set-Toggle $tgKill $false }
    }
    Save-All
}
function Save-All {
    try {
        Set-Ini 'frame_rate' $segFps.Tag.Value
        Set-Ini 'stream_budget' $segVram.Tag.Value
        Save-Settings
    } catch {}
}
function Reset-Settings {
    Set-SegValue $segProf 'Series S'; Set-SegValue $segFps '60'; Set-SegValue $segVram 'default'; Set-SegValue $segHeap $heapAuto
    Set-Toggle $tgPower $true; Set-Toggle $tgPrio $true; Set-Toggle $tgGame $true; Set-Toggle $tgKill $false
    Save-All
}
function Save-Settings {
    @{ profile = $segProf.Tag.Value; heap = $segHeap.Tag.Value; power = $tgPower.Tag.On; prio = $tgPrio.Tag.On
       game = $tgGame.Tag.On; kill = $tgKill.Tag.On } | ConvertTo-Json | Set-Content $Saved
}
$fv = Get-Ini 'frame_rate' '60'; if (@('30', '40', '60') -contains $fv) { Set-SegValue $segFps $fv }
if (Test-Path $Saved) {
    try {
        $s = Get-Content $Saved -Raw | ConvertFrom-Json
        if ($s.profile) { Set-SegValue $segProf $s.profile }
        if ($s.heap) { Set-SegValue $segHeap $s.heap }
        Set-Toggle $tgPower $s.power; Set-Toggle $tgPrio $s.prio; Set-Toggle $tgGame $s.game; Set-Toggle $tgKill $s.kill
    } catch {}
}

$script:cacheAt = [datetime]::MinValue; $script:cacheN = 0
function Set-Chip($lbl, $text, $color) { $lbl.Text = [string][char]0x25CF + ' ' + $text; $lbl.ForeColor = $color }
function Refresh-Status {
    $ready = $true
    if (Test-Path (Join-Path $Bin 'larp.exe')) { Set-Chip $chipExe 'larp.exe found' $Good } else { Set-Chip $chipExe 'larp.exe missing' $Bad; $ready = $false }
    $gd = $null; if (Test-Path $GameDir) { $gd = (Get-Content $GameDir -Raw).Trim() }
    if ($gd -and (Test-Path $gd)) { Set-Chip $chipGame 'Game folder set' $Good } else { Set-Chip $chipGame 'Game folder not set' $Bad; $ready = $false }
    if (((Get-Date) - $script:cacheAt).TotalSeconds -gt 30) {
        $script:cacheN = 0
        if (Test-Path $Pipes) { $script:cacheN = (Get-ChildItem $Pipes -File -ErrorAction SilentlyContinue | Measure-Object).Count }
        $script:cacheAt = Get-Date
    }
    $n = $script:cacheN
    if ($n -gt 70000) { Set-Chip $chipCache 'Shader cache built' $Good }
    elseif ($n -gt 0) { Set-Chip $chipCache "Shader cache $([Math]::Min(99, [int]($n / 750)))% - let it finish" $Warn }
    else { Set-Chip $chipCache 'No shader cache: first start takes 30-60 min' $Warn }
    if ($ready) {
        $lblTitle.Text = 'Ready to play'; $lblSub.ForeColor = $Dim
        $lblSub.Text = "$ver  |  Changes save automatically."
        $script:play.Enabled = $true; $script:play.BackColor = $Accent; $script:play.ForeColor = $OnAccent
    } else {
        $lblTitle.Text = 'Setup needed'; $lblSub.ForeColor = $Warn
        $lblSub.Text = 'Open Tools and use "Pick folder" to point the launcher at your game.'
        $script:play.Enabled = $false; $script:play.BackColor = $Card; $script:play.ForeColor = $Dim
    }
}

Show-Page 'Play'
$f.Add_Shown({ Refresh-Status })
$f.Add_Activated({ Refresh-Status })
$f.ShowInTaskbar = $true
[Windows.Forms.Application]::Run($f)
