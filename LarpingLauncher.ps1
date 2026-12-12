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
$AppVersion = '1.2.0'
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
function Get-IniAt($path, $key, $default) {
    if (-not $path -or -not (Test-Path $path)) { return $default }
    $m = Select-String -Path $path -Pattern "^\s*$key\s*=\s*(.*?)\s*$" | Select-Object -First 1
    if ($m) { return $m.Matches[0].Groups[1].Value } else { return $default }
}
function Set-IniAt($path, $key, $value, $append = $false) {
    if (-not $path -or -not (Test-Path $path)) { return }
    $lines = [IO.File]::ReadAllLines($path); $found = $false; $changed = $false
    for ($i = 0; $i -lt $lines.Length; $i++) {
        if ($lines[$i] -match "^\s*$key\s*=") {
            $found = $true
            if ($lines[$i] -ne "$key = $value") { $lines[$i] = "$key = $value"; $changed = $true }
            break
        }
    }
    if (-not $found) { if ($append) { $lines += "$key = $value"; $changed = $true } else { return } }
    if ($changed) { [IO.File]::WriteAllLines($path, $lines, (New-Object Text.UTF8Encoding($false))) }
}
function Get-SettingsPath {
    $d = Join-Path $Root 'data'
    if (-not (Test-Path $d)) { return $null }
    $f1 = Get-ChildItem -Path (Join-Path $d '*\settings.ini') -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($f1) { return $f1.FullName }
    $f2 = Join-Path $d 'settings.ini'
    if (Test-Path $f2) { return $f2 }
    return $null
}
function Get-InstalledVersion {
    foreach ($name in 'BUILD.txt', 'README.txt') {
        $p = Join-Path $Root $name
        if (Test-Path $p) {
            $m = Select-String -Path $p -Pattern 'v\d+\.\d+[0-9A-Za-z\.\-]*' | Select-Object -First 1
            if ($m) { return $m.Matches[0].Value.TrimEnd('.', '-') }
        }
    }
    $exe = Join-Path $Bin 'larp.exe'
    if (Test-Path $exe) { try { $pv = (Get-Item $exe).VersionInfo.ProductVersion; if ($pv) { return "v$pv" } } catch {} }
    return ''
}
$iniMap = @{ 'Default' = 'default'; 'Off' = 'off'; 'On' = 'on'; 'Boost' = 'boost'; 'DLSS' = 'dlss'; 'FSR' = 'fsr'
             'Quality' = 'quality'; 'Balanced' = 'balanced'; 'Performance' = 'performance'; 'Full' = 'full'
             '1 down' = '1 level down'; '2 down' = '2 levels down' }
function ConvTo-Ini($text) { if ($iniMap.ContainsKey($text)) { return $iniMap[$text] } else { return "$text".ToLower() } }
function Pick-GameFolder {
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pick the folder that contains game_scarlett_master.exe`r`n(your GAME files. This is not the Larp folder and not the bin folder.)"
    $dlg.ShowNewFolderButton = $false
    try {
        if (Test-Path $GameDir) { $cur = (Get-Content $GameDir -TotalCount 1).Trim(); if ($cur -and (Test-Path $cur)) { $dlg.SelectedPath = $cur } }
    } catch {}
    if ($dlg.ShowDialog() -ne 'OK') { return $false }
    $pick = $dlg.SelectedPath.TrimEnd('\')
    $hit = $null
    foreach ($cand in @($pick, (Join-Path $pick 'game'))) {
        if (Test-Path -LiteralPath (Join-Path $cand 'game_scarlett_master.exe')) { $hit = $cand; break }
    }
    if (-not $hit) {
        [void][Windows.Forms.MessageBox]::Show("I could not find game_scarlett_master.exe in:`n$pick`n`nPick the folder that has that file in it (often a folder called 'game' inside the game's own folder).", 'Game folder', 'OK', 'Warning')
        return $false
    }
    Set-Content -Path $GameDir -Value $hit -Encoding UTF8
    return $true
}
function Start-UpdateFlow {
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pick your OLD Larp folder: the one that CONTAINS the 'bin' folder (not the bin folder itself).`r`nThat is where your saves (data) and shader cache (cache) live."
    $dlg.ShowNewFolderButton = $false
    $dlg.SelectedPath = (Split-Path -Parent $Root)
    if ($dlg.ShowDialog() -ne 'OK') { return }
    $old = $dlg.SelectedPath.TrimEnd('\')
    if ((Split-Path -Leaf $old) -ieq 'bin' -and (Test-Path -LiteralPath (Join-Path $old 'larp.exe'))) { $old = (Split-Path -Parent $old) }
    if (-not (Test-Path -LiteralPath (Join-Path $old 'bin\larp.exe'))) {
        [void][Windows.Forms.MessageBox]::Show("That is not a Larp folder: there is no bin\larp.exe inside:`n$old`n`nPick the folder that contains the 'bin' folder.", 'Old Larp folder', 'OK', 'Warning')
        return
    }
    if ($old -ieq $Root.TrimEnd('\')) {
        [void][Windows.Forms.MessageBox]::Show('That is the folder you are using right now. Pick the OLD one.', 'Old Larp folder', 'OK', 'Warning')
        return
    }
    $ans = [Windows.Forms.MessageBox]::Show("Shader cache from:`n$old`n`nYes = COPY it (safe: the old folder keeps working, needs free disk space)`nNo = MOVE it (instant, the old folder loses its cache)`nCancel = stop", 'Copy or move the cache?', 'YesNoCancel', 'Question')
    if ($ans -eq 'Cancel') { return }
    $mode = if ($ans -eq 'Yes') { 'Copy' } else { 'Move' }
    Run-Window (Join-Path $Bin 'update-from-old-folder.ps1') "-From `"$old`" -Mode $mode"
}
function Get-VerKey($tag) {
    if ("$tag" -match '^v?(\d+)\.(\d+)\.(\d+)(?:-rc\.?(\d+))?$') {
        $rc = 9999; if ($Matches[4]) { $rc = [int]$Matches[4] }
        return @([int]$Matches[1], [int]$Matches[2], [int]$Matches[3], $rc)
    }
    return $null
}
function Compare-VerKey($a, $b) {
    for ($i = 0; $i -lt 4; $i++) { if ($a[$i] -lt $b[$i]) { return -1 }; if ($a[$i] -gt $b[$i]) { return 1 } }
    return 0
}
function Write-UserEnv {
    # Keeps our own block inside user.env (read by launch.ps1 AFTER its defaults, so it wins). Your own lines stay untouched.
    $uf = Join-Path $Root 'user.env'
    $begin = '# --- LarpingLauncher (managed block: change it in the launcher) ---'
    $end = '# --- end LarpingLauncher ---'
    $old = @(); if (Test-Path $uf) { $old = [IO.File]::ReadAllLines($uf) }
    $keep = New-Object System.Collections.ArrayList; $skip = $false
    foreach ($ln in $old) {
        if ($ln -eq $begin) { $skip = $true; continue }
        if ($ln -eq $end) { $skip = $false; continue }
        if (-not $skip) { [void]$keep.Add($ln) }
    }
    $mine = New-Object System.Collections.ArrayList
    $pm = @{ 'PlayStation' = 'playstation'; 'PC keys' = 'keys'; 'Xbox' = 'xbox' }
    if ($pm.ContainsKey($segPrompt.Tag.Value)) { [void]$mine.Add('LARP_PROMPTS=' + $pm[$segPrompt.Tag.Value]) }
    if ($segInput.Tag.Value -eq 'Keyboard + mouse') { [void]$mine.Add('LARP_CONTROLS=mnk') }
    elseif ($segInput.Tag.Value -eq 'Controller') { [void]$mine.Add('LARP_CONTROLS=pad') }
    if (-not $tgDs.Tag.On) { [void]$mine.Add('LARP_DS_TRIGGERS=') }
    if ($mine.Count -gt 0) {
        if ($keep.Count -gt 0 -and $keep[$keep.Count - 1] -ne '') { [void]$keep.Add('') }
        [void]$keep.Add($begin); foreach ($m in $mine) { [void]$keep.Add($m) }; [void]$keep.Add($end)
    }
    while ($keep.Count -gt 0 -and $keep[$keep.Count - 1] -eq '') { $keep.RemoveAt($keep.Count - 1) }
    [string[]]$new = $keep.ToArray()
    if ($new.Count -eq 0) { if (Test-Path $uf) { Remove-Item $uf -Force }; return }
    if (-not (Test-Path $uf) -or (($old -join "`n") -ne ($new -join "`n"))) {
        [IO.File]::WriteAllLines($uf, $new, (New-Object Text.UTF8Encoding($false)))
    }
}
function Open-ControlsFile {
    $c = Join-Path $Root 'controls.ini'
    if (-not (Test-Path $c)) {
        $ex = Join-Path $Root 'controls.example.ini'
        if (-not (Test-Path $ex)) { $ex = Join-Path $Root 'controls_example.ini' }
        if (Test-Path $ex) { Copy-Item $ex $c }
    }
    if (Test-Path $c) { Start-Process notepad.exe $c }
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
param([int]$Prio, [string]$Guid, [int]$Full, [string]$Exe, [int]$Delay, [int]$Admin, [int]$KillExplorer)
$p = $null
for ($i = 0; $i -lt 900 -and -not $p; $i++) {
    $p = Get-Process -Name larp -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $p) { Start-Sleep -Seconds 1 }
}
try {
    if ($p) {
        if ($Prio) { try { $p.PriorityClass = 'High' } catch {} }
        if ($Exe -and (Test-Path $Exe)) {
            if ($Delay -gt 0) { Start-Sleep -Seconds $Delay }
            try {
                $wd = Split-Path -Parent $Exe
                if ($Admin) { Start-Process -FilePath $Exe -WorkingDirectory $wd -Verb RunAs }
                else { Start-Process -FilePath $Exe -WorkingDirectory $wd }
            } catch {}
        }
        if ($Full) {
            try {
                Add-Type -AssemblyName System.Windows.Forms
                Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
public class LlWin {
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int hh, uint f);
}
"@
                [void][LlWin]::SetProcessDPIAware()
                $h = [IntPtr]::Zero
                for ($i = 0; $i -lt 600 -and $h -eq [IntPtr]::Zero; $i++) {
                    $p.Refresh(); $h = $p.MainWindowHandle
                    if ($h -eq [IntPtr]::Zero) { Start-Sleep -Seconds 2 }
                }
                if ($h -ne [IntPtr]::Zero) {
                    Start-Sleep -Seconds 4
                    $bd = [Windows.Forms.Screen]::FromHandle($h).Bounds
                    $st = [LlWin]::GetWindowLong($h, -16)
                    [void][LlWin]::SetWindowLong($h, -16, ($st -band (-bnot 0x00CF0000)))
                    [void][LlWin]::SetWindowPos($h, [IntPtr]::Zero, $bd.X, $bd.Y, $bd.Width, $bd.Height, 0x0060)
                }
            } catch {}
        }
        if ($KillExplorer) { try { Get-Process -Name explorer -ErrorAction SilentlyContinue | Stop-Process -Force } catch {} }
        $p.WaitForExit()
    }
} finally {
    if ($KillExplorer) {
        try { Start-Sleep -Seconds 1; if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe } } catch {}
    }
    if ($Guid) { powercfg /setactive $Guid | Out-Null }
}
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
        $b.Add_Click({ param($s, $e) Set-SegValue $s.Tag.Seg $s.Text; $s.Tag.Seg.Tag.Touched = $true; Save-All })
        $b.Add_MouseEnter({ param($s, $e) if (-not $s.Tag.Sel) { $s.BackColor = $SegHover; $s.ForeColor = $Text } })
        $b.Add_MouseLeave({ param($s, $e) if (-not $s.Tag.Sel) { $s.BackColor = $SegBg; $s.ForeColor = $Dim } })
        $seg.Controls.Add($b); Set-Round $b 7; [void]$seg.Tag.Buttons.Add($b)
        $x += $widths[$k] + 2
    }
    Set-Round $seg 9; Set-SegValue $seg $value; $seg.BringToFront()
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
    $p.BringToFront()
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
    $parent.Controls.Add($b); Set-Round $b 8; $b.BringToFront(); return $b
}

# ---------- form ----------
$gpu = Get-Gpu
$ver = ''; $bt = Join-Path $Root 'BUILD.txt'
if (Test-Path $bt) { $ver = (Get-Content $bt -TotalCount 1).Trim() }
$verTok = Get-InstalledVersion
$verShort = if ($verTok) { "LarpCity $verTok" } else { 'version not found' }
if (-not $ver) { $ver = $verShort }
$script:Settings = Get-SettingsPath
$script:iniSegs = New-Object System.Collections.ArrayList
$script:extraPath = ''; $script:healthRan = $false

$f = New-Object Windows.Forms.Form
$f.Text = 'LarpingLauncher'; $f.ClientSize = New-Object Drawing.Size(940, 660)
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
$sidebar = New-Panel $f 0 0 200 660 $Side
[void](New-Text $sidebar 'LARPING' 18 20 22 $Text $true 0 0 $true)
$pill = New-Panel $sidebar 20 62 84 20 $Accent
$pillText = New-Object Windows.Forms.Label
$pillText.Text = 'LAUNCHER'; $pillText.Dock = 'Fill'; $pillText.TextAlign = 'MiddleCenter'
$pillText.Font = New-Object Drawing.Font('Segoe UI', 7.5, [Drawing.FontStyle]::Bold)
$pillText.ForeColor = $OnAccent; $pillText.BackColor = $Accent
$pill.Controls.Add($pillText); Set-Round $pill 6
[void](New-Text $sidebar "v$AppVersion" 112 63 8 $Dim)

$pages = @{}; $navBtns = @{}
$navBar = New-Panel $sidebar 0 0 3 22 $Accent
function Show-Page($name) {
    if ($name -eq 'Health' -and -not $script:healthRan) { $script:healthRan = $true; Run-Health }
    foreach ($k in $pages.Keys) { $pages[$k].Visible = ($k -eq $name) }
    foreach ($k in $navBtns.Keys) {
        $b = $navBtns[$k]
        if ($k -eq $name) { $b.BackColor = $Card; $b.ForeColor = $Text; $navBar.Top = $b.Top + 8; $navBar.BringToFront() }
        else { $b.BackColor = $Side; $b.ForeColor = $Dim }
    }
}
$ny = 112
foreach ($n in 'Play', 'Graphics', 'Controls', 'Launch', 'PC Setup', 'Health', 'Tools') {
    $b = New-Object Windows.Forms.Button
    $b.Text = "      $n"; $b.TextAlign = 'MiddleLeft'; $b.Location = New-Object Drawing.Point(12, $ny); $b.Size = New-Object Drawing.Size(176, 38)
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.TabStop = $false; $b.Cursor = 'Hand'
    $b.Font = New-Object Drawing.Font('Segoe UI', 10.5, [Drawing.FontStyle]::Bold)
    $b.Tag = $n
    $b.Add_Click({ param($s, $e) Show-Page $s.Tag })
    $sidebar.Controls.Add($b); Set-Round $b 9; $navBtns[$n] = $b; $ny += 43
}
$uc = New-Panel $sidebar 12 452 176 72 $Card
[void](New-Text $uc 'GAME VERSION' 12 9 7.5 $Accent $true)
[void](New-Text $uc $verShort 12 26 9 $Text $true 156 20)
$lblUpdSide = New-Text $uc '' 12 46 8.5 $Dim $true 156 18
Set-Round $uc 10
$gc = New-Panel $sidebar 12 538 176 112 $Card
[void](New-Text $gc 'YOUR GPU' 12 10 7.5 $Accent $true)
$gname = if ($gpu) { $gpu.Name -replace '^NVIDIA GeForce ', '' } else { 'Not detected' }
[void](New-Text $gc $gname 12 28 10 $Text $true 152 22)
$gvram = if ($gpu) { "$([math]::Round($gpu.Mb / 1024, 1)) GB VRAM" } else { 'nvidia-smi not found' }
[void](New-Text $gc $gvram 12 52 9 $Dim $false 152 18)
$heapAuto = if ($gpu -and $gpu.Mb -gt 10600) { '2048' } else { '1024' }
[void](New-Text $gc "Suggested shader heap: $heapAuto MB" 12 78 8 $Dim $false 156 28)
Set-Round $gc 10

# ----- pages -----
foreach ($n in 'Play', 'Graphics', 'Controls', 'Launch', 'PC Setup', 'Health', 'Tools') {
    $pg = New-Panel $f 200 0 740 660 $Main; $pg.Visible = $false; $pages[$n] = $pg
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
$chipCache = New-Text $pp '' 360 400 9.5 $Text $true
$script:play = New-Action $pp 'PLAY' $R 428 660 {
    if ($script:running) {
        $ans = [Windows.Forms.MessageBox]::Show('Close the game now? Anything you have not saved in the game is lost.', 'Stop game', 'YesNo', 'Warning')
        if ($ans -eq 'Yes') { Get-Process -Name larp -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Seconds 1; Refresh-Status }
        return
    }
    if ($script:needGame) { if (Pick-GameFolder) { Refresh-Status }; return }
    $useExtras = $true
    $cs0 = Get-CacheState (Get-CacheInfo)
    if (($tgFull.Tag.On -or $tgExtra.Tag.On) -and $script:cacheAt -gt [datetime]::MinValue -and $cs0.State -ne 'ready') {
        $ans = [Windows.Forms.MessageBox]::Show("Your shader cache is not ready, so this start will compile shaders (slow, once).`n`nFullscreen and injectors can slow that down, so it is better to skip them this time.`n`nYes = start with them anyway`nNo = start without them (this time only)`nCancel = do not start", 'First start', 'YesNoCancel', 'Warning')
        if ($ans -eq 'Cancel') { return }
        if ($ans -eq 'No') { $useExtras = $false }
    }
    if ($tgKill.Tag.On) {
        $ans = [Windows.Forms.MessageBox]::Show('This will close browsers, Discord and Spotify. Continue?', 'Close apps', 'YesNo', 'Warning')
        if ($ans -ne 'Yes') { return }
        'chrome', 'msedge', 'firefox', 'discord', 'spotify' | ForEach-Object { Stop-Process -Name $_ -Force -ErrorAction SilentlyContinue }
    }
    Save-All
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
    $extraOn = ($useExtras -and $tgExtra.Tag.On -and $script:extraPath -and (Test-Path $script:extraPath))
    if ($useExtras -and $tgExtra.Tag.On -and -not $extraOn) { [void][Windows.Forms.MessageBox]::Show('The extra program you chose was not found, so it was skipped.', 'Launch options') }
    $when = $segWhen.Tag.Value; $delay = [int]$segDelay.Tag.Value; $adm = if ($tgAdmin.Tag.On) { 1 } else { 0 }
    if ($extraOn -and $when -eq 'Before game') {
        try {
            $wd = Split-Path -Parent $script:extraPath
            if ($adm) { Start-Process -FilePath $script:extraPath -WorkingDirectory $wd -Verb RunAs } else { Start-Process -FilePath $script:extraPath -WorkingDirectory $wd }
            if ($delay -gt 0) { Start-Sleep -Seconds $delay }
        } catch {}
    }
    $flag = ''
    if ($segProf.Tag.Value -eq 'Series S') { $flag = '-SeriesS' }
    if ($tgIntro.Tag.On) { $flag = ("$flag -Intro").Trim() }
    $launch = Join-Path $Bin 'launch.ps1'
    if (-not (Test-Path $launch)) { [void][Windows.Forms.MessageBox]::Show('bin\launch.ps1 not found.'); return }
    Run-Window $launch $flag
    $exeAfter = ''; if ($extraOn -and $when -ne 'Before game') { $exeAfter = $script:extraPath }
    $prio = if ($tgPrio.Tag.On) { 1 } else { 0 }
    $full = if ($useExtras -and $tgFull.Tag.On) { 1 } else { 0 }
    $kx = if ($tgExplorer.Tag.On) { 1 } else { 0 }
    if ($prio -or $oldGuid -or $full -or $exeAfter -or $kx) {
        Start-Process $Ps -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$HelperPath`" -Prio $prio -Guid `"$oldGuid`" -Full $full -Exe `"$exeAfter`" -Delay $delay -Admin $adm -KillExplorer $kx"
    }
    $f.Close()
} $true
$script:play.Height = 64; $script:play.Top = 428; $script:play.Font = New-Object Drawing.Font('Segoe UI', 18, [Drawing.FontStyle]::Bold); Set-Round $script:play 12
[void](New-Text $pp 'In game:  F9 performance panel (FPS, 1% lows, VRAM)  |  F10 settings (upscaler, frame generation, Reflex)  |  F7 first-person view' 40 512 8.5 $Dim)
[void](New-Text $pp 'To close the game: press Alt+F4, or open this launcher again and press STOP GAME.' 40 532 8.5 $Dim)

# ===== GRAPHICS =====
$gp = $pages['Graphics']
[void](New-Text $gp 'Graphics' 40 30 26 $Text $true)
$gsubText = 'Saved straight into the game''s settings.ini. Most changes apply at once in game.'
if (-not $script:Settings) { $gsubText = 'Start the game once so it can create settings.ini, then come back here.' }
[void](New-Text $gp $gsubText 42 80 9.5 $Dim 660 20)
$y = 112
$gfx = @(
    @('Upscaler', 'What upscales the picture. DLSS suits NVIDIA.', 'upscaler', @('Default', 'Off', 'DLSS', 'FSR')),
    @('Upscaler mode', 'Lower modes draw fewer pixels: faster.', 'upscaler_mode', @('Default', 'Quality', 'Balanced', 'Performance')),
    @('Frame generation', 'Extra frames between real ones (2x-6x).', 'frame_generation', @('Default', 'Off', '2x', '3x', '4x', '5x', '6x')),
    @('Reflex', 'Lower input delay on NVIDIA cards.', 'reflex', @('Default', 'Off', 'On', 'Boost')),
    @('Texture detail', 'Lower it if the VRAM row in F9 fills up.', 'texture_detail', @('Default', 'Full', '1 down', '2 down')),
    @('Window size', 'Resolution the game uses. Needs a restart.', 'resolution', @('Default', '1920x1080', '2560x1440', '3840x2160'))
)
foreach ($gr in $gfx) {
    $items = @($gr[3]); $key = $gr[2]
    $cur = 'default'; if ($script:Settings) { $cur = Get-IniAt $script:Settings $key 'default' }
    $sel = $null
    foreach ($it in $items) { if ((ConvTo-Ini $it) -eq $cur) { $sel = $it } }
    if (-not $sel) { $items += $cur; $sel = $cur }
    $est = 6; foreach ($it in $items) { $est += [Math]::Max(52, $it.Length * 8 + 26) + 2 }
    New-Row $gp $y $gr[0] $gr[1] ([Math]::Max(150, 640 - $est))
    $seg = New-Segment $gp $items $sel $R $y
    $seg.Tag.Ini = $key; $seg.Tag.Touched = $false
    [void]$script:iniSegs.Add($seg)
    $y += 54
}
[void](New-Panel $gp 40 $y 660 1 $Line)

# ===== CONTROLS =====
$cp = $pages['Controls']
[void](New-Text $cp 'Controls' 40 30 26 $Text $true)
[void](New-Text $cp 'Input, prompts and mouse. Saved into controls.ini where they belong.' 42 80 9.5 $Dim)
$cini = Join-Path $Root 'controls.ini'
$y = 112
New-Row $cp $y 'Input mode' 'Auto switches between keyboard/mouse and pad.' 340
$segInput = New-Segment $cp @('Auto', 'Keyboard + mouse', 'Controller') 'Auto' $R $y
$y += 54
New-Row $cp $y 'Button prompts' 'Which button icons the game shows. Auto follows your last device.' 330
$segPrompt = New-Segment $cp @('Auto', 'PlayStation', 'PC keys', 'Xbox') 'Auto' $R $y
$y += 54
New-Row $cp $y 'Control layout' 'Classic PC, Modern, or your own custom keys.' 330
$lv = (Get-IniAt $cini 'profile' 'classic').ToLower()
$layoutNow = if ($lv -eq 'modern') { 'Modern' } elseif ($lv -eq 'custom') { 'Custom' } else { 'Classic' }
$segLayout = New-Segment $cp @('Classic', 'Modern', 'Custom') $layoutNow $R $y
$y += 54
New-Row $cp $y 'Mouse sensitivity' 'Look speed. 1.0 is the game default.' 300
$sensItems = @('0.5', '0.75', '1.0', '1.5', '2.0')
$curS = Get-IniAt $cini 'sensitivity' '1.0'
$selS = $null
foreach ($it in $sensItems) { try { if ([double]$it -eq [double]$curS) { $selS = $it } } catch {} }
if (-not $selS) { $sensItems += $curS; $selS = $curS }
$segSens = New-Segment $cp $sensItems $selS $R $y
$y += 54
New-Row $cp $y 'Invert mouse Y' 'Flips up and down for the mouse camera.' 400
$tgInvert = New-Toggle $cp $R $y ((Get-IniAt $cini 'invert_y' '0') -eq '1')
$y += 54
New-Row $cp $y 'Keyboard driving' 'W / S gas and brake, A / D steer at the wheel.' 400
$tgKbd = New-Toggle $cp $R $y ((Get-IniAt $cini 'keyboard_driving' '1') -ne '0')
$y += 54
New-Row $cp $y 'Adaptive triggers (DualSense)' 'Trigger resistance on a PlayStation pad.' 400
$tgDs = New-Toggle $cp $R $y $true
$y += 54
New-Row $cp $y 'Your own keys' 'Edit controls.ini here, or F10 > Controls in game.' 400
[void](New-Action $cp 'Open file' $R $y 120 { Open-ControlsFile })
[void](New-Panel $cp 40 ($y + 54) 660 1 $Line)

# ===== LAUNCH OPTIONS =====
$lp = $pages['Launch']
[void](New-Text $lp 'Launch options' 40 30 26 $Text $true)
[void](New-Text $lp 'Extra things to do when you press Play. Everything saves automatically.' 42 80 9.5 $Dim)
$y = 112
New-Row $lp $y 'Fullscreen (borderless)' 'Experimental. Not on the very first start: let the shaders finish first.' 400
$tgFull = New-Toggle $lp $R $y $false
$y += 54
New-Row $lp $y 'Play the intro video' 'Off skips it (the default).' 400
$tgIntro = New-Toggle $lp $R $y $false
$y += 54
New-Row $lp $y 'Run another program' 'Mod tools or injectors. Not on the very first start: it slows shader building.' 400
$tgExtra = New-Toggle $lp $R $y $false
$y += 54
[void](New-Panel $lp 40 $y 660 1 $Line)
[void](New-Text $lp 'Program to run' 40 ($y + 8) 10.5 $Text $true)
$lblExtra = New-Text $lp 'No program chosen' 40 ($y + 31) 9 $Dim $false 400 18
$lblExtra.AutoEllipsis = $true
[void](New-Action $lp 'Browse...' $R $y 110 {
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Title = 'Choose the program to run with the game'
    $dlg.Filter = 'Programs (*.exe;*.bat;*.cmd;*.lnk)|*.exe;*.bat;*.cmd;*.lnk|All files (*.*)|*.*'
    if ($dlg.ShowDialog() -eq 'OK') { $script:extraPath = $dlg.FileName; Set-ExtraLabel; Save-All }
})
$y += 54
New-Row $lp $y 'Start it' 'Before the game opens, or once the game is running.' 300
$segWhen = New-Segment $lp @('Before game', 'After game starts') 'Before game' $R $y
$y += 54
New-Row $lp $y 'Delay' 'Seconds to wait after that moment.' 330
$segDelay = New-Segment $lp @('0', '5', '10', '20') '0' $R $y
$y += 54
New-Row $lp $y 'Run as administrator' 'Windows asks first (UAC). Most injectors need this on.' 400
$tgAdmin = New-Toggle $lp $R $y $false
$y += 54
New-Row $lp $y 'Mods folder' 'The game has a built-in loader for mod DLL / ASI files.' 400
[void](New-Action $lp 'Open folder' $R $y 120 {
    $md = Join-Path $Root 'mods'
    if (-not (Test-Path $md)) { New-Item -ItemType Directory -Path $md | Out-Null }
    Start-Process explorer.exe $md
})
[void](New-Panel $lp 40 ($y + 54) 660 1 $Line)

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
$y += 54
New-Row $pgSetup $y 'Close Windows Explorer' 'Experimental, frees little RAM. No taskbar or desktop until the game closes.' 440
$tgExplorer = New-Toggle $pgSetup $R $y $false
[void](New-Panel $pgSetup 40 ($y + 54) 660 1 $Line)

# ===== HEALTH =====
$hp = $pages['Health']
[void](New-Text $hp 'Health check' 40 30 26 $Text $true)
[void](New-Text $hp 'A quick look before you play. Nothing runs once the game is open.' 42 80 9.5 $Dim)
[void](New-Action $hp 'Run check' $R 22 120 { Run-Health } $true)
$healthLbl = @{}
$y = 112
foreach ($hn in 'Graphics driver', 'VRAM in use now', 'Free RAM', 'Page file', 'Game drive', 'Shader cache', 'Game Mode and power plan') {
    New-Row $hp $y $hn ''
    $hl = New-Text $hp '' 300 ($y + 13) 10 $Dim $true 400 26
    $hl.TextAlign = 'MiddleRight'
    $healthLbl[$hn] = $hl
    $y += 54
}
[void](New-Panel $hp 40 $y 660 1 $Line)

# ===== TOOLS =====
$tp = $pages['Tools']
[void](New-Text $tp 'Tools' 40 30 26 $Text $true)
[void](New-Text $tp 'Setup, maintenance and shortcuts.' 42 80 9.5 $Dim)
$hagsLabel = if (Get-HagsOn) { 'Turn off' } else { 'Turn on' }
$tools = @(
    @('Game folder', 'Pick the folder that has game_scarlett_master.exe.', 'Pick folder', { if (Pick-GameFolder) { Refresh-Status } }),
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
    @('Updates', '', 'Old folder...', { Start-UpdateFlow }),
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
    if ($t[0] -eq 'Updates') {
        [void](New-Panel $tp 40 $y 660 1 $Line)
        [void](New-Text $tp 'Updates' 40 ($y + 8) 10.5 $Text $true)
        $lblUpdTools = New-Text $tp '' 112 ($y + 10) 9 $Dim $true 300 18
        [void](New-Text $tp "Installed: $verShort. Old folder... moves saves and cache from an older Larp folder." 40 ($y + 31) 8.5 $Dim $false 410 18)
        [void](New-Action $tp 'Releases' ($R - 130) $y 110 { Start-Process 'https://git.larpcity.xyz/larpcity/larp/releases' })
        [void](New-Action $tp $t[2] $R $y 120 $t[3])
        $y += 54
        continue
    }
    New-Row $tp $y $t[0] $t[1] 440
    [void](New-Action $tp $t[2] $R $y 120 $t[3] ($t[0] -eq 'Shortcut'))
    $y += 54
}
New-Row $tp $y 'Check for updates on start' 'One request to the public release list. Nothing about you is sent.' 440
$tgUpd = New-Toggle $tp $R $y $true
$y += 54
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
function Set-ExtraLabel {
    if ($script:extraPath) { $lblExtra.Text = $script:extraPath; $lblExtra.ForeColor = $Text } else { $lblExtra.Text = 'No program chosen'; $lblExtra.ForeColor = $Dim }
}
function Set-ControlsValue($key, $value, $default) {
    $c = Join-Path $Root 'controls.ini'
    if (-not (Test-Path $c)) {
        if ("$value" -eq "$default") { return }
        $ex = Join-Path $Root 'controls.example.ini'
        if (-not (Test-Path $ex)) { $ex = Join-Path $Root 'controls_example.ini' }
        if (Test-Path $ex) { Copy-Item $ex $c } else { return }
    }
    $cur = Get-IniAt $c $key $default
    if ("$cur" -eq "$value") { return }
    try { if ([double]$cur -eq [double]$value) { return } } catch {}
    Set-IniAt $c $key $value $true
}
function Save-Settings {
    @{ launcherVersion = $AppVersion
       profile = $segProf.Tag.Value; heap = $segHeap.Tag.Value; power = $tgPower.Tag.On; prio = $tgPrio.Tag.On
       game = $tgGame.Tag.On; kill = $tgKill.Tag.On; explorer = $tgExplorer.Tag.On; full = $tgFull.Tag.On; intro = $tgIntro.Tag.On
       prompts = $segPrompt.Tag.Value; input = $segInput.Tag.Value; dsTriggers = $tgDs.Tag.On
       extra = $tgExtra.Tag.On; extraPath = $script:extraPath; when = $segWhen.Tag.Value
       delay = $segDelay.Tag.Value; admin = $tgAdmin.Tag.On; updCheck = $tgUpd.Tag.On } | ConvertTo-Json | Set-Content $Saved
}
function Save-All {
    try {
        Set-Ini 'frame_rate' $segFps.Tag.Value
        Set-Ini 'stream_budget' $segVram.Tag.Value
        Set-ControlsValue 'profile' $segLayout.Tag.Value.ToLower() 'classic'
        Set-ControlsValue 'sensitivity' $segSens.Tag.Value '1.0'
        Set-ControlsValue 'invert_y' $(if ($tgInvert.Tag.On) { '1' } else { '0' }) '0'
        Set-ControlsValue 'keyboard_driving' $(if ($tgKbd.Tag.On) { '1' } else { '0' }) '1'
        if ($script:Settings) {
            foreach ($sg in $script:iniSegs) { if ($sg.Tag.Touched) { Set-IniAt $script:Settings $sg.Tag.Ini (ConvTo-Ini $sg.Tag.Value) } }
        }
        Write-UserEnv
        Save-Settings
    } catch {}
}
function Reset-Settings {
    Set-SegValue $segProf 'Series S'; Set-SegValue $segFps '60'; Set-SegValue $segVram 'default'; Set-SegValue $segHeap $heapAuto
    Set-Toggle $tgPower $true; Set-Toggle $tgPrio $true; Set-Toggle $tgGame $true; Set-Toggle $tgKill $false; Set-Toggle $tgExplorer $false
    Set-Toggle $tgFull $false; Set-Toggle $tgIntro $false; Set-SegValue $segPrompt 'Auto'; Set-SegValue $segInput 'Auto'; Set-Toggle $tgDs $true
    Set-Toggle $tgExtra $false; Set-Toggle $tgAdmin $false; Set-Toggle $tgUpd $true
    Set-SegValue $segWhen 'Before game'; Set-SegValue $segDelay '0'; $script:extraPath = ''; Set-ExtraLabel
    Save-All
}
function Get-JsonBool($v, $default) { if ($null -eq $v) { return $default } else { return [bool]$v } }
$fv = Get-Ini 'frame_rate' '60'; if (@('30', '40', '60') -contains $fv) { Set-SegValue $segFps $fv }
if (Test-Path $Saved) {
    try {
        $s = Get-Content $Saved -Raw | ConvertFrom-Json
        if ($s.profile) { Set-SegValue $segProf $s.profile }
        if ($s.heap) { Set-SegValue $segHeap $s.heap }
        Set-Toggle $tgPower (Get-JsonBool $s.power $true); Set-Toggle $tgPrio (Get-JsonBool $s.prio $true)
        Set-Toggle $tgGame (Get-JsonBool $s.game $true); Set-Toggle $tgKill (Get-JsonBool $s.kill $false)
        Set-Toggle $tgExplorer (Get-JsonBool $s.explorer $false)
        Set-Toggle $tgFull (Get-JsonBool $s.full $false); Set-Toggle $tgIntro (Get-JsonBool $s.intro $false)
        Set-Toggle $tgExtra (Get-JsonBool $s.extra $false); Set-Toggle $tgAdmin (Get-JsonBool $s.admin $false)
        Set-Toggle $tgDs (Get-JsonBool $s.dsTriggers $true); Set-Toggle $tgUpd (Get-JsonBool $s.updCheck $true)
        if ($s.prompts -and $s.prompts -ne 'Default') { Set-SegValue $segPrompt $s.prompts }
        if ($s.input) { Set-SegValue $segInput $s.input }
        if ($s.when) { Set-SegValue $segWhen $s.when }
        if ($s.delay) { Set-SegValue $segDelay "$($s.delay)" }
        if ($s.extraPath) { $script:extraPath = [string]$s.extraPath }
    } catch {}
}
Set-ExtraLabel

# ---------- background work (never blocks the window) ----------
$script:cacheAt = [datetime]::MinValue; $script:cacheN = 0; $script:cacheBytes = [int64]0; $script:cacheNewest = [datetime]::MinValue
$script:bgBusy = $false; $script:bgHandle = $null; $script:bgShell = $null; $script:pendHealth = $false; $script:pendUpd = $false
$script:running = $false; $script:needGame = $false
$BgScript = {
    param($Pipes, $Root, $Health, $CheckUpdate)
    $res = @{}
    $n = 0; $bytes = [int64]0; $newest = [datetime]::MinValue
    try {
        if (Test-Path $Pipes) {
            $di = New-Object IO.DirectoryInfo($Pipes)
            foreach ($fi in $di.EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) {
                $n++; $bytes += $fi.Length
                if ($fi.LastWriteTime -gt $newest) { $newest = $fi.LastWriteTime }
            }
        }
    } catch {}
    $res.N = $n; $res.Bytes = $bytes; $res.Newest = $newest
    if ($Health) {
        $h = @{}
        try {
            $o = & nvidia-smi --query-gpu=driver_version,memory.used,memory.total --format=csv,noheader,nounits 2>$null
            if ($o) { $q = ($o | Select-Object -First 1).Split(','); $h.Drv = $q[0].Trim(); $h.Used = [int]$q[1].Trim(); $h.Tot = [int]$q[2].Trim() }
        } catch {}
        try {
            $os = Get-WmiObject Win32_OperatingSystem
            $h.FreeGb = [Math]::Round($os.FreePhysicalMemory / 1MB, 1); $h.TotGb = [Math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        } catch {}
        try { $cs = Get-WmiObject Win32_ComputerSystem; $h.AutoPage = [bool]$cs.AutomaticManagedPagefile; $h.PageKnown = $true } catch {}
        try {
            if ($Root -match '^([A-Za-z]):') {
                $dl = $Matches[1]
                $dinfo = New-Object IO.DriveInfo($dl)
                $h.Dl = $dl; $h.FreeG = [Math]::Round($dinfo.AvailableFreeSpace / 1GB, 0); $h.Type = 'type unknown'
                try { $mt = (Get-Partition -DriveLetter $dl -ErrorAction Stop | Get-Disk -ErrorAction Stop | Get-PhysicalDisk -ErrorAction Stop).MediaType; if ($mt) { $h.Type = "$mt" } } catch {}
            }
        } catch {}
        $h.Gm = 'on'
        try { if ((Get-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -ErrorAction Stop).AutoGameModeEnabled -eq 0) { $h.Gm = 'off' } } catch {}
        try { $h.Plan = ((powercfg /getactivescheme) -join ' ') -replace '^.*\((.*)\).*$', '$1' } catch { $h.Plan = 'unknown' }
        $res.H = $h
    }
    if ($CheckUpdate) {
        $res.Upd = @{ Ok = $false }
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $urls = @('https://git.larpcity.xyz/api/v1/repos/larpcity/larp/releases?limit=30', 'https://api.github.com/repos/larpcity/larp/releases?per_page=30')
            foreach ($u in $urls) {
                try {
                    $r = Invoke-RestMethod -Uri $u -TimeoutSec 8 -Headers @{ 'User-Agent' = 'LarpingLauncher' } -ErrorAction Stop
                    $tags = @($r | Where-Object { -not $_.draft } | ForEach-Object { "$($_.tag_name)" })
                    if ($tags.Count -gt 0) { $res.Upd = @{ Ok = $true; Tags = $tags }; break }
                } catch {}
            }
        } catch {}
    }
    return $res
}
function Get-CacheInfo { return @{ N = $script:cacheN; Bytes = $script:cacheBytes; Newest = $script:cacheNewest } }
function Get-CacheState($ci) {
    $gb = [Math]::Round($ci.Bytes / 1GB, 1)
    $et = $null
    $exe = Join-Path $Bin 'larp.exe'
    if (Test-Path $exe) { $et = (Get-Item $exe).LastWriteTime }
    if ($ci.N -eq 0) { return @{ State = 'none'; Color = $Warn; Short = 'No shader cache: 1st start is slow'; Long = 'Empty: the first start builds it (30-60 min)' } }
    if ($et -and $et -gt $ci.Newest) { return @{ State = 'outdated'; Color = $Warn; Short = 'Cache outdated: rebuilds next start'; Long = "Built by an older version ($gb GB, $($ci.N) files): the next start rebuilds it once" } }
    if ($ci.N -ge 50000 -or $ci.Bytes -ge 1.5GB) { return @{ State = 'ready'; Color = $Good; Short = "Shader cache ready ($gb GB)"; Long = "Ready: $($ci.N) files, $gb GB" } }
    return @{ State = 'partial'; Color = $Warn; Short = "Shader cache partial ($gb GB)"; Long = "Partial: $($ci.N) files, $gb GB. Let the first start finish" }
}
function Set-Health($name, $text, $color) { $healthLbl[$name].Text = $text; $healthLbl[$name].ForeColor = $color }
function Apply-Health($h) {
    if ($h.Drv) { Set-Health 'Graphics driver' "NVIDIA driver $($h.Drv)" $Good } else { Set-Health 'Graphics driver' 'nvidia-smi not found' $Warn }
    if ($null -ne $h.Used) {
        if ($h.Used -lt 1200) { Set-Health 'VRAM in use now' "$($h.Used) MB of $($h.Tot) MB: plenty free" $Good }
        else { Set-Health 'VRAM in use now' "$($h.Used) MB of $($h.Tot) MB used by other apps: close some" $Warn }
    } else { Set-Health 'VRAM in use now' 'Unknown' $Dim }
    if ($null -ne $h.FreeGb) {
        if ($h.FreeGb -ge 6) { Set-Health 'Free RAM' "$($h.FreeGb) GB free of $($h.TotGb) GB" $Good } else { Set-Health 'Free RAM' "$($h.FreeGb) GB free of $($h.TotGb) GB: close apps" $Warn }
    } else { Set-Health 'Free RAM' 'Unknown' $Dim }
    if ($h.PageKnown) {
        if ($h.AutoPage) { Set-Health 'Page file' 'System managed' $Good } else { Set-Health 'Page file' 'Custom size: "System managed" avoids memory crashes' $Warn }
    } else { Set-Health 'Page file' 'Unknown' $Dim }
    if ($h.Dl) {
        $txt = "$($h.Dl): $($h.Type), $($h.FreeG) GB free"
        if ($h.Type -eq 'HDD') { Set-Health 'Game drive' "$txt (slow: expect texture pop-in)" $Warn }
        elseif ($h.FreeG -lt 20) { Set-Health 'Game drive' "$txt (low space)" $Warn }
        else { Set-Health 'Game drive' $txt $Good }
    } else { Set-Health 'Game drive' 'Network or unknown path' $Dim }
    $cs = Get-CacheState (Get-CacheInfo)
    Set-Health 'Shader cache' $cs.Long $cs.Color
    if ($h.Gm -eq 'off') { Set-Health 'Game Mode and power plan' "Game Mode off | plan: $($h.Plan)" $Warn } else { Set-Health 'Game Mode and power plan' "Game Mode on | plan: $($h.Plan)" $Good }
}
function Set-UpdateUi($color, $short, $long) {
    $dot = [string][char]0x25CF + ' '
    $lblUpdSide.Text = $dot + $short; $lblUpdSide.ForeColor = $color
    $lblUpdTools.Text = $dot + $long; $lblUpdTools.ForeColor = $color
}
function Apply-Update($u) {
    $inst = Get-VerKey $verTok
    if (-not $u -or -not $u.Ok) { Set-UpdateUi $Dim "Can't check right now" "Couldn't check for updates"; return }
    if (-not $inst) { Set-UpdateUi $Dim 'Version unknown' 'Installed version not found'; return }
    $instStable = ($inst[3] -eq 9999)
    $best = $null; $bestTag = ''
    foreach ($t in $u.Tags) {
        $k = Get-VerKey $t
        if (-not $k) { continue }
        if ($instStable -and $k[3] -ne 9999) { continue }
        if (-not $best -or (Compare-VerKey $k $best) -gt 0) { $best = $k; $bestTag = $t }
    }
    if (-not $best) { Set-UpdateUi $Dim 'No release found' 'No matching release found'; return }
    if ((Compare-VerKey $best $inst) -gt 0) { Set-UpdateUi $Warn "Update: $bestTag" "Update available: $bestTag" }
    else { Set-UpdateUi $Good 'Up to date' "Up to date ($verTok)" }
}
function Start-BgScan($health, $upd) {
    if ($script:bgBusy) { if ($health) { $script:pendHealth = $true }; if ($upd) { $script:pendUpd = $true }; return }
    $script:bgBusy = $true; $script:bgHealth = [bool]$health; $script:bgUpd = [bool]$upd
    try {
        $sh = [PowerShell]::Create()
        [void]$sh.AddScript($BgScript.ToString()).AddArgument($Pipes).AddArgument($Root).AddArgument([bool]$health).AddArgument([bool]$upd)
        $script:bgShell = $sh; $script:bgHandle = $sh.BeginInvoke()
        $script:bgTimer.Start()
    } catch { $script:bgBusy = $false; $script:bgHandle = $null }
}
function Check-Bg {
    if (-not $script:bgHandle -or -not $script:bgHandle.IsCompleted) { return }
    $script:bgTimer.Stop()
    $out = $null
    try { $out = $script:bgShell.EndInvoke($script:bgHandle) } catch {}
    try { $script:bgShell.Dispose() } catch {}
    $script:bgBusy = $false; $script:bgHandle = $null
    $res = $null; if ($out -and $out.Count -gt 0) { $res = $out[0] }
    if ($res) {
        $script:cacheN = [int]$res.N; $script:cacheBytes = [int64]$res.Bytes; $script:cacheNewest = [datetime]$res.Newest; $script:cacheAt = Get-Date
        if ($script:bgHealth -and $res.H) { Apply-Health $res.H }
        if ($script:bgUpd) { Apply-Update $res.Upd }
        Refresh-Status
    } elseif ($script:bgUpd) { Apply-Update @{ Ok = $false } }
    if ($script:pendHealth -or $script:pendUpd) {
        $ph = $script:pendHealth; $pu = $script:pendUpd; $script:pendHealth = $false; $script:pendUpd = $false
        Start-BgScan $ph $pu
    }
}
function Run-Health {
    foreach ($k in $healthLbl.Keys) { $healthLbl[$k].Text = 'Checking...'; $healthLbl[$k].ForeColor = $Dim }
    Start-BgScan $true $false
}
$script:bgTimer = New-Object Windows.Forms.Timer
$script:bgTimer.Interval = 300
$script:bgTimer.Add_Tick({ Check-Bg })
$f.Add_FormClosing({ try { $script:bgTimer.Stop() } catch {} })
Set-UpdateUi $Dim 'Not checked yet' 'Not checked yet'

function Set-Chip($lbl, $text, $color) { $lbl.Text = [string][char]0x25CF + ' ' + $text; $lbl.ForeColor = $color }
function Set-PlayButton($text, $back, $hover, $fore) {
    $script:play.Text = $text; $script:play.BackColor = $back; $script:play.ForeColor = $fore
    $script:play.Tag = @{ N = $back; H = $hover }
}
function Refresh-Status {
    $exeOk = Test-Path (Join-Path $Bin 'larp.exe')
    if ($exeOk) { Set-Chip $chipExe 'larp.exe found' $Good } else { Set-Chip $chipExe 'larp.exe missing' $Bad }
    $gd = ''
    if (Test-Path $GameDir) { try { $gd = (Get-Content $GameDir -TotalCount 1).Trim() } catch {} }
    $gameOk = [bool]($gd -and (Test-Path -LiteralPath (Join-Path $gd 'game_scarlett_master.exe')))
    if ($gameOk) { Set-Chip $chipGame 'Game found' $Good }
    elseif ($gd) { Set-Chip $chipGame 'Game not found in that folder' $Bad }
    else { Set-Chip $chipGame 'Game folder not set' $Bad }
    if ($script:cacheAt -eq [datetime]::MinValue) { Set-Chip $chipCache 'Checking shader cache...' $Dim }
    else { $cs = Get-CacheState (Get-CacheInfo); Set-Chip $chipCache $cs.Short $cs.Color }
    $script:running = [bool](Get-Process -Name larp -ErrorAction SilentlyContinue)
    $script:needGame = $false
    $script:play.Enabled = $true
    if ($script:running) {
        $lblTitle.Text = 'Game is running'; $lblSub.ForeColor = $Dim; $lblSub.Text = 'Press STOP GAME to close it.'
        Set-PlayButton 'STOP GAME' $Bad (C '#ff8585') $Text
    } elseif ($exeOk -and $gameOk) {
        $lblTitle.Text = 'Ready to play'; $lblSub.ForeColor = $Dim
        $lblSub.Text = "$ver  |  Changes save automatically."
        Set-PlayButton 'PLAY' $Accent $AccentHover $OnAccent
    } elseif ($exeOk) {
        $script:needGame = $true
        $lblTitle.Text = 'One quick step'; $lblSub.ForeColor = $Warn
        $lblSub.Text = 'Tell the launcher where your game files are (the folder with game_scarlett_master.exe).'
        Set-PlayButton 'PICK GAME FOLDER' $Warn (C '#ffc57a') (C '#1b1405')
    } else {
        $lblTitle.Text = 'Setup needed'; $lblSub.ForeColor = $Warn
        $lblSub.Text = 'Put LarpingLauncher.exe inside your Larp folder, next to the bin folder.'
        $script:play.Enabled = $false; Set-PlayButton 'PLAY' $Card $Card $Dim
    }
    if (((Get-Date) - $script:cacheAt).TotalSeconds -gt 60) { Start-BgScan $false $false }
}

Show-Page 'Play'
$f.Add_Shown({ Refresh-Status; if ($tgUpd.Tag.On) { Start-BgScan $false $true } })
$f.Add_Activated({ Refresh-Status })
$f.ShowInTaskbar = $true
[Windows.Forms.Application]::Run($f)
