param(
    [ValidateSet('Install','Uninstall','Status')][string]$Action='Status',
    # Rocksmith 2014 folder; found through Steam when omitted.
    [string]$GameDir='',
    # Do not wait for Enter at the end (tests).
    [switch]$NoPause,
    # Tests only: display modes to use instead of this PC's list, e.g. "1920x1080;3440x1440". "none" = no mode.
    [string]$TestDisplayModes='',
    # Log file (default %LOCALAPPDATA%\RS2014IntegratedMod\logs\<action>_<time>.log).
    [string]$LogFile='',
    # Tests only: where the song table tool keeps the previous table (default %LOCALAPPDATA%\RS2014IntegratedMod\song_table_backup).
    [string]$SongTableBackupDir='',
    [switch]$Elevated
)
# Rocksmith 2014 Visual Overhaul installer (formerly "Integrated Mod"; the log folder RS2014IntegratedMod and the game folder records keep their names) (Windows PowerShell 5.1). One script for both parts:
#  Supported game: the current Steam build 16576867 only (patch.json game_build, exe.original). An older build's exe
#  (exe.old_builds, e.g. the 2017 exe a7258461) is refused with nothing changed.
#  crowd part : real/anime crowd, 17 venues, lighting, HD highway UI, tone and volume features. Every changed game file
#               is built from the player's own original (crowd\*.delta), Rocksmith2014.exe gets exe.edits (4 GB flag,
#               none when exe.edits is empty), the runtime (d3d9.dll + ini/csv) is copied, the originals stay in
#               <game>\HDModBackup. A runtime entry with "absent": true (the crowd DLL slot until a DLL for this build
#               exists) is not shipped: an older bundle's DLL there (its known list) is removed, another mod's is left.
#  ultrawide  : dinput8.dll proxy + ultrawide\ (payload\build.json), installed only when this PC lists 5120x2160 or
#               3440x1440, and only when patch.json ultrawide_enabled is not false (no payload in the bundle then).
# Nothing is changed unless every input matches its pinned SHA-256. Files of other mods (RS_ASIO.dll, RS_ASIO.ini,
# avrt.dll, another d3d9.dll ...) are never touched; another mod's dinput8.dll is kept as dinput8_chain.dll.
# User settings (crowd_tone_edit.csv, crowd_input_gain.ini, changed ini/csv, changed ultrawide\ultrawide.ini) stay.
# Every message is shown in Korean, then English. This file is UTF-8 with BOM (needed by Windows PowerShell 5.1).
$ErrorActionPreference='Stop'
$here=Split-Path -Parent $MyInvocation.MyCommand.Path
$root=Split-Path -Parent $here
$crowdDir=Join-Path $root 'crowd'
$uwPayload=Join-Path $root 'ultrawide\payload'

# ---------------------------------------------------------------- output
if (-not $LogFile) {
    $logDir=Join-Path $env:LOCALAPPDATA 'RS2014IntegratedMod\logs'
    try { [void](New-Item -ItemType Directory -Force -Path $logDir) } catch {}
    $LogFile=Join-Path $logDir ('{0}_{1}.log' -f $Action.ToLowerInvariant(),(Get-Date).ToString('yyyyMMdd_HHmmss'))
}
$script:utf8=New-Object Text.UTF8Encoding($true)
function Log-Line([string]$t) { try { [IO.File]::AppendAllText($LogFile,$t+"`r`n",$script:utf8) } catch {} }
# Korean line, then the same in English.
function Say([string]$ko,[string]$en) {
    if ($ko) { Write-Host $ko; Log-Line $ko }
    if ($en) { Write-Host $en; Log-Line $en }
}
function Note([string]$t) { Write-Host $t; Log-Line $t }   # language-neutral lines (paths, hashes, progress)
function Done([int]$code) {
    Log-Line ("exit $code")
    if (-not $NoPause) { Write-Host ''; [void](Read-Host 'Enter 키를 누르면 창이 닫힙니다 / Press Enter to close') }
    exit $code
}
# Error carrying both languages.
function Fail([string]$ko,[string]$en,[int]$code=1) { $e=New-Object Exception ($ko+"`n"+$en); $e.Data['code']=$code; throw $e }

# Console "Quick Edit": a click in the window pauses the script until a key is pressed. Turn it off here.
try {
    Add-Type -Namespace RSMod -Name Console -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int n);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(System.IntPtr h, uint m);
'@
    $h=[RSMod.Console]::GetStdHandle(-10);$m=0
    if ([RSMod.Console]::GetConsoleMode($h,[ref]$m)) { [void][RSMod.Console]::SetConsoleMode($h,(($m -band (-bnot 0x40)) -bor 0x80)) }
} catch {}

function Hash([string]$p) { if (Test-Path -LiteralPath $p -PathType Leaf) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() } else { $null } }
function Writable([string]$dir) {
    try { $probe=Join-Path $dir ('.rsmod_write_'+[Guid]::NewGuid().ToString('N'));[IO.File]::WriteAllText($probe,'');Remove-Item -LiteralPath $probe -Force;return $true } catch { return $false }
}

# ---------------------------------------------------------------- game folder
function Find-Game {
    $roots=@()
    foreach ($key in 'HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam') {
        $v=Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($v.SteamPath) { $roots+=($v.SteamPath -replace '/','\') }
        if ($v.InstallPath) { $roots+=$v.InstallPath }
    }
    $libs=@('C:\Program Files (x86)\Steam')
    foreach ($r in ($roots | Select-Object -Unique)) {
        $libs+=$r
        $vdf=Join-Path $r 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            foreach ($mm in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw),'"path"\s+"([^"]+)"')) { $libs+=($mm.Groups[1].Value -replace '\\\\','\') }
        }
    }
    foreach ($lib in ($libs | Select-Object -Unique)) {
        $dir=Join-Path $lib 'steamapps\common\Rocksmith2014'
        if (Test-Path -LiteralPath (Join-Path $dir 'Rocksmith2014.exe')) { return $dir }
    }
    Say 'Rocksmith 2014 게임 폴더를 찾지 못했습니다.' 'The Rocksmith 2014 folder was not found.'
    $typed=Read-Host '게임 폴더 경로를 입력하세요 / Type the game folder path'
    if ($typed) { $typed=$typed.Trim('"',' ') }
    if ($typed -and (Test-Path -LiteralPath (Join-Path $typed 'Rocksmith2014.exe'))) { return $typed }
    Fail '게임 폴더를 찾지 못했습니다. INSTALL.cmd "게임 폴더 경로" 형식으로 지정하세요.' 'Game folder not found. Run it as: INSTALL.cmd "game folder path".'
}

try {
    $info=Get-Content -LiteralPath (Join-Path $crowdDir 'patch.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $uwOn=-not (@($info.PSObject.Properties.Name) -contains 'ultrawide_enabled') -or [bool]$info.ultrawide_enabled
    $uwBuild=if ($uwOn) { Get-Content -LiteralPath (Join-Path $uwPayload 'build.json') -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    Say ("Rocksmith 2014 Visual Overhaul {0} ({1}), 지원 게임: Steam build {2}" -f $info.version,$info.variant_ko,$info.game_build) ("Rocksmith 2014 Visual Overhaul {0} ({1}), supported game: Steam build {2}" -f $info.version,$info.variant_en,$info.game_build)
    if ($GameDir) { $GameDir=$GameDir.Trim('"',' ').TrimEnd('\') }
    if (-not $GameDir) { $GameDir=Find-Game }
    if (-not (Test-Path -LiteralPath (Join-Path $GameDir 'Rocksmith2014.exe'))) { Fail "게임 폴더가 아닙니다(Rocksmith2014.exe 없음): $GameDir" "Not a game folder (no Rocksmith2014.exe): $GameDir" }
    $game=(Resolve-Path -LiteralPath $GameDir).ProviderPath.TrimEnd('\')
} catch {
    Say $_.Exception.Message ''
    Done 1
}

# ---------------------------------------------------------------- elevation (Program Files needs it)
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$admin=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($Action -ne 'Status' -and -not $admin -and -not $Elevated) {
    $need=@($game,(Join-Path $game 'venues'),(Join-Path $game 'base'))
    if (@($need | Where-Object { -not ((Test-Path -LiteralPath $_) -and (Writable $_)) }).Count) {
        Say '게임 폴더에 쓰려면 관리자 권한이 필요합니다. 관리자 창에서 계속합니다(Windows가 허용할지 묻습니다).' 'Writing to the game folder needs administrator rights. Continuing in an administrator window (Windows will ask).'
        $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$MyInvocation.MyCommand.Path+'"'),'-Action',$Action,'-GameDir',('"'+$game+'"'),'-Elevated','-LogFile',('"'+$LogFile+'"'))
        if ($TestDisplayModes) { $a+=@('-TestDisplayModes',('"'+$TestDisplayModes+'"')) }
        if ($SongTableBackupDir) { $a+=@('-SongTableBackupDir',('"'+$SongTableBackupDir+'"')) }
        try { $child=Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList $a; exit $child.ExitCode }
        catch { Say '관리자 권한을 받지 못했습니다. 아무것도 바꾸지 않았습니다.' 'Administrator rights were not granted. Nothing was changed.'; Done 1 }
    }
}

# ---------------------------------------------------------------- crowd part: state
$backup=Join-Path $game 'HDModBackup'
$exe=Join-Path $game 'Rocksmith2014.exe'
$deltas=@($info.deltas)
$runtime=@($info.runtime)
$dllSlot=$runtime | Where-Object { $_.kind -eq 'dll' } | Select-Object -First 1
$dllAbsent=[bool]($dllSlot -and $dllSlot.absent)
function G([string]$rel) { Join-Path $game ($rel -replace '/','\') }
function B([string]$rel) { Join-Path $backup ($rel -replace '/','\') }
function KnownLabel($list,[string]$h) { foreach ($k in @($list)) { if ($k.sha256 -eq $h) { return $k.label } }; return $null }

function Crowd-State {
    $s=[ordered]@{exe=(Hash $exe);files=@{};unknown=@();family=@();ours=$true;stock=$true;filesStock=$true;userChanged=@();missingUser=@();dll='absent';dllLabel=''}
    # exe.patched equals exe.original when this bundle sets no exe flag
    if ($s.exe -eq $info.exe.original) { } elseif ($s.exe -eq $info.exe.patched) { $s.stock=$false } else { $s.unknown+='Rocksmith2014.exe';$s.stock=$false }
    if ($s.exe -ne $info.exe.patched) { $s.ours=$false }
    foreach ($f in $deltas) {
        $h=Hash (G $f.path)
        if ($h -eq $f.patched) { $st='ours' }
        elseif ($h -eq $f.original) { $st='original' }
        elseif ($h -and (KnownLabel $f.known $h)) { $st='family';$s.family+=('{0} ({1})' -f $f.path,(KnownLabel $f.known $h)) }
        else { $st='unknown';$s.unknown+=$f.path }
        $s.files[$f.path]=$st
        if ($st -ne 'ours') { $s.ours=$false }
        if ($st -ne 'original') { $s.stock=$false;$s.filesStock=$false }
    }
    # filesStock: every game file original, the exe original or only 4 GB flagged (no other mod part counted)
    if ($s.exe -ne $info.exe.original -and $s.exe -ne $info.exe.patched) { $s.filesStock=$false }
    foreach ($f in $runtime) {
        $h=Hash (G $f.path)
        if ($f.kind -eq 'dll' -and $f.absent) {
            # no crowd DLL in this bundle: none is right; an older bundle's is ours to remove; another mod's stays
            if (-not $h) { $s.dll='absent' }
            elseif (KnownLabel $f.known $h) { $s.dll='family';$s.dllLabel=(KnownLabel $f.known $h);$s.ours=$false;$s.stock=$false }
            else { $s.dll='foreign' }
        } elseif ($f.kind -eq 'dll') {
            if (-not $h) { $s.dll='absent';$s.ours=$false }
            elseif ($h -eq $f.patched) { $s.dll='ours';$s.stock=$false }
            elseif (KnownLabel $f.known $h) { $s.dll='family';$s.dllLabel=(KnownLabel $f.known $h);$s.ours=$false;$s.stock=$false }
            else { $s.dll='foreign';$s.ours=$false;$s.stock=$false }
        } elseif ($f.kind -eq 'user') {
            if (-not $h) { $s.missingUser+=$f.path;$s.ours=$false }
            elseif ($h -ne $f.patched -and -not (KnownLabel $f.known $h)) { $s.userChanged+=$f.path }
        } else {
            if ($h -ne $f.patched) { $s.ours=$false }
        }
    }
    return $s
}
function Backup-Valid {
    if (-not (Test-Path -LiteralPath $backup)) { return $false }
    foreach ($f in $deltas) { if ((Hash (B $f.path)) -ne $f.original) { return $false } }
    return (Hash (B 'Rocksmith2014.exe')) -eq $info.exe.original
}
function Apply-Delta([string]$delta,[string]$source,[string]$target) {
    $d=[IO.File]::OpenRead($delta);$s=[IO.File]::OpenRead($source);$t=[IO.File]::Create($target)
    try {
        $r=[IO.BinaryReader]::new($d);$buf=New-Object byte[] (4MB);$next=256MB
        if ([Text.Encoding]::ASCII.GetString($r.ReadBytes(8)) -ne 'CRDELTA1') { throw 'delta format' }
        while ($true) {
            $op=$r.ReadByte()
            if ($op -eq 2) { break }
            if ($op -eq 0) { $off=$r.ReadInt64();$len=$r.ReadInt32();[void]$s.Seek($off,'Begin');$from=$s }
            elseif ($op -eq 1) { $len=$r.ReadInt32();$from=$d }
            else { throw 'delta format' }
            while ($len -gt 0) {
                $n=$from.Read($buf,0,[Math]::Min($len,$buf.Length))
                if ($n -le 0) { throw 'delta truncated' }
                $t.Write($buf,0,$n);$len-=$n
                if ($t.Position -ge $next) { Note ('      {0} MB' -f [int]($t.Position/1MB));$next+=256MB }
            }
        }
    } finally { $t.Dispose();$s.Dispose();$d.Dispose() }
}
# Our runtime file, or one shipped by an earlier/sibling bundle: ours to replace or remove.
function Runtime-Ours($f,[string]$h) { return $h -and (($h -eq $f.patched) -or [bool](KnownLabel $f.known $h)) }
function Remove-Runtime([switch]$KeepUser) {
    $kept=@()
    foreach ($f in $runtime) {
        $p=G $f.path;$h=Hash $p
        if (-not $h) { continue }
        if (Runtime-Ours $f $h) { Remove-Item -LiteralPath $p -Force }
        elseif ($f.kind -eq 'user') { $kept+=$f.path }
        elseif ($f.kind -eq 'fixed') { Remove-Item -LiteralPath $p -Force }   # our fixed tables, changed by hand: still ours
        # a d3d9.dll we do not know is another mod's: left alone
    }
    # runtime subfolders (crowd_fonts): removed when empty; a file the user put there keeps the folder
    foreach ($d in @($runtime | ForEach-Object { Split-Path ($_.path -replace '/','\') -Parent } | Where-Object { $_ } | Select-Object -Unique)) { $q=Join-Path $game $d; if ((Test-Path -LiteralPath $q -PathType Container) -and -not (Get-ChildItem -LiteralPath $q -Force)) { Remove-Item -LiteralPath $q -Force } }
    Remove-OffDll
    return $kept
}
# d3d9.dll turned off by tools\CROWD_DLL_OFF.cmd (moved to CrowdDllOff\): ours, so it goes too.
function Remove-OffDll {
    $off=Join-Path $game 'CrowdDllOff';$offDll=Join-Path $off 'd3d9.dll'
    $dllInfo=$runtime | Where-Object { $_.kind -eq 'dll' } | Select-Object -First 1
    if ((Test-Path -LiteralPath $offDll) -and (Runtime-Ours $dllInfo (Hash $offDll))) {
        Remove-Item -LiteralPath $offDll -Force
        $sf=Join-Path $off 'd3d9.sha256'; if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force }
        if (-not (Get-ChildItem -LiteralPath $off -Force)) { Remove-Item -LiteralPath $off -Force }
    }
}
# Files of features that left the bundle (patch.json retired, e.g. the tone volume correction 2026-11-28): a copy with a
# known hash (put there by an earlier bundle or kit) is removed; a copy the user changed is kept and reported.
function Remove-Retired {
    $removed=@();$kept=@()
    foreach ($f in @($info.retired)) {
        if (-not $f) { continue }
        $p=G $f.path;$h=Hash $p
        if (-not $h) { continue }
        if (KnownLabel $f.known $h) { Remove-Item -LiteralPath $p -Force; $removed+=$f.path } else { $kept+=$f.path }
    }
    if ($removed.Count) { Say ('  이 판에서 빠진 소리 기능(톤 볼륨 보정·톤 측정)의 예전 파일을 지웠습니다: {0}' -f ($removed -join ', ')) ('  Removed the old files of a feature this build no longer has (tone volume correction / tone measuring): {0}' -f ($removed -join ', ')) }
    if ($kept.Count) { Say ('  소리 기능 파일이 예전 설치본 내용과 달라(사용자가 바꾼 것) 남겨 두었습니다: {0}. 이 판은 이 기능을 넣지 않으니 필요 없으면 게임을 끈 뒤 직접 지우세요.' -f ($kept -join ', ')) ('  Sound feature files differ from what an earlier bundle put there (changed by you), so they were kept: {0}. This build no longer has the feature; delete them yourself (game closed) if you do not need them.' -f ($kept -join ', ')) }
}
# The maker's own files (patch.json personal: song grade table, amp gain, tone editor): not shipped, never touched.
function Personal-Files { @(foreach ($n in @($info.personal)) { if ($n -and (Test-Path -LiteralPath (G $n))) { $n } }) }
# Song grade table (2026-11-29): tools\song_table.ps1 reads the song files (read only) and writes crowd_song_energy.csv
# (rows already there stay, only new songs are added; crowd_song_energy_override.csv wins). Both files are personal:
# install never removes or overwrites them, uninstall keeps them. The install runs the tool once at the end; when it
# fails the install still succeeds (tools\UPDATE_SONG_TABLE.cmd can be run later).
$songTableFiles='crowd_song_energy.csv','crowd_song_energy_override.csv'
function Song-Table {
    $tool=Join-Path $root 'tools\song_table.ps1'
    if (-not (Test-Path -LiteralPath $tool)) { return }
    $hasSongs=(Test-Path -LiteralPath (G 'songs.psarc')) -or ((Test-Path -LiteralPath (G 'dlc')) -and @(Get-ChildItem -LiteralPath (G 'dlc') -Filter *.psarc -File -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1).Count)
    if (-not $hasSongs) { Say '[곡 등급 표] 건너뜀: 곡 파일(songs.psarc, dlc\*.psarc)이 없습니다.' '[Song grade table] skipped: no song files (songs.psarc, dlc\*.psarc).'; return }
    Say '[곡 등급 표] 곡 파일을 읽어 crowd_song_energy.csv를 만들거나 새 곡만 더합니다(곡 파일은 읽기만 함). 처음에는 2분 안팎 걸립니다.' '[Song grade table] Reading the song files to make crowd_song_energy.csv or add new songs to it (song files are only read). The first time takes about 2 minutes.'
    $stLog=[IO.Path]::Combine([IO.Path]::GetDirectoryName($LogFile),[IO.Path]::GetFileNameWithoutExtension($LogFile)+'_song_table.log')
    $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$tool+'"'),'-GameDir',('"'+$game+'"'),'-NoPause','-LogFile',('"'+$stLog+'"'))
    if ($SongTableBackupDir) { $a+=@('-BackupDir',('"'+$SongTableBackupDir+'"')) }
    $code=-1
    try { $p=Start-Process powershell.exe -ArgumentList $a -NoNewWindow -Wait -PassThru; $code=$p.ExitCode } catch { Log-Line ("song table start: "+$_.Exception.Message) }
    if (Test-Path -LiteralPath $stLog) { foreach ($l in [IO.File]::ReadAllLines($stLog)) { if ($l -notmatch '^problem\t') { Log-Line ("  song_table| "+$l) } } }
    Note "  song table log / 기록: $stLog"
    if ($code -eq 0) { Say '  곡 등급 표 완료. CDLC를 추가한 뒤에는 tools\UPDATE_SONG_TABLE.cmd를 실행하면 새 곡만 더해집니다.' '  Song grade table done. After adding CDLC, run tools\UPDATE_SONG_TABLE.cmd to add the new songs.' }
    else { Say '  곡 등급 표를 만들지 못했습니다. 설치는 끝났고, 표가 없는 곡은 보통 등급(2)으로 동작합니다. 나중에 tools\UPDATE_SONG_TABLE.cmd를 실행해 보세요.' '  The song grade table could not be made. The install is finished; songs not in the table use the normal grade (2). Try tools\UPDATE_SONG_TABLE.cmd later.' }
}
function Restore-Game {
    # Every game file that is not the original goes back to it; unknown ones too (only called when the backup is valid).
    foreach ($f in $deltas) { if ((Hash (G $f.path)) -ne $f.original) { Copy-Item -LiteralPath (B $f.path) -Destination (G $f.path) -Force } }
    if ((Hash $exe) -ne $info.exe.original) { Copy-Item -LiteralPath (B 'Rocksmith2014.exe') -Destination $exe -Force }
}

# ---------------------------------------------------------------- ultrawide part
$uw=Join-Path $game 'ultrawide';$proxy=Join-Path $game 'dinput8.dll';$chain=Join-Path $game 'dinput8_chain.dll';$uwRecord=Join-Path $uw 'installed.json'
$uwIniDefault=if ($uwOn) { ($uwBuild.files | Where-Object { $_.path -eq 'ultrawide\ultrawide.ini' }).sha256.ToLowerInvariant() } else { '' }
$uwSizes=@('5120x2160','3440x1440')
function Display-Modes {
    if ($TestDisplayModes) { if ($TestDisplayModes -eq 'none') { return @() }; return @($TestDisplayModes -split '[;, ]+' | Where-Object { $_ }) }
    Add-Type -Namespace RSMod -Name Display -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
public struct DISPLAY_DEVICE { public int cb; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string DeviceName;
  [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string DeviceString; public int StateFlags;
  [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string DeviceID; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string DeviceKey; }
[StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
public struct DEVMODE { [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmDeviceName;
  public short dmSpecVersion; public short dmDriverVersion; public short dmSize; public short dmDriverExtra; public int dmFields;
  public int dmPositionX; public int dmPositionY; public int dmDisplayOrientation; public int dmDisplayFixedOutput;
  public short dmColor; public short dmDuplex; public short dmYResolution; public short dmTTOption; public short dmCollate;
  [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string dmFormName; public short dmLogPixels;
  public int dmBitsPerPel; public int dmPelsWidth; public int dmPelsHeight; public int dmDisplayFlags; public int dmDisplayFrequency;
  public int dmICMMethod; public int dmICMIntent; public int dmMediaType; public int dmDitherType; public int dmReserved1; public int dmReserved2;
  public int dmPanningWidth; public int dmPanningHeight; }
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern bool EnumDisplayDevices(string dev, int i, ref DISPLAY_DEVICE dd, int flags);
[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
public static string[] Modes() {
  var list = new System.Collections.Generic.List<string>();
  for (int i = 0; ; i++) {
    var dd = new DISPLAY_DEVICE(); dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
    if (!EnumDisplayDevices(null, i, ref dd, 0)) break;
    if ((dd.StateFlags & 1) == 0) continue;                     // attached to the desktop
    for (int j = -1; ; j++) {                                    // -1 = current mode, then every listed mode
      var dm = new DEVMODE(); dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
      if (!EnumDisplaySettings(dd.DeviceName, j, ref dm)) { if (j < 0) continue; break; }
      string s = dm.dmPelsWidth + "x" + dm.dmPelsHeight; if (!list.Contains(s)) list.Add(s);
    }
  }
  return list.ToArray();
}
'@ -ErrorAction SilentlyContinue
    return @([RSMod.Display]::Modes())
}
function UW-State {
    $s=[ordered]@{installed=$false;version='';chained=$false;proxyOk=$false;keptIni=$false;probeStale=$false;foreignProxy=$false}
    if (Test-Path -LiteralPath $uwRecord) {
        $rec=Get-Content -LiteralPath $uwRecord -Raw | ConvertFrom-Json
        $s.installed=$true;$s.version=$rec.version;$s.chained=[bool]$rec.chained
        $s.proxyOk=(Hash $proxy) -eq ([string]$rec.proxySha256).ToLowerInvariant()
        $probe=Join-Path $uw 'probe.txt'
        if (Test-Path -LiteralPath $probe) {
            $first=([IO.File]::ReadAllLines($probe))[0].Trim().ToLowerInvariant()
            $s.probeStale=$first -ne (Hash (Join-Path $env:windir 'SysWOW64\d3d9.dll'))
        }
    } else {
        if (Test-Path -LiteralPath (Join-Path $uw 'ultrawide.ini')) { $s.keptIni=$true }
        if (Test-Path -LiteralPath $proxy) { $s.foreignProxy=$true }
    }
    return $s
}
function UW-Install {
    $previous=if (Test-Path -LiteralPath $uwRecord) { Get-Content -LiteralPath $uwRecord -Raw | ConvertFrom-Json } else { $null }
    $payloadProxy=Hash (Join-Path $uwPayload 'dinput8.dll')
    $chained=[bool]($previous -and $previous.chained)
    if (Test-Path -LiteralPath $proxy) {
        $current=Hash $proxy
        $ours=$current -eq $payloadProxy -or ($previous -and $current -eq ([string]$previous.proxySha256).ToLowerInvariant())
        if (-not $ours) {
            Move-Item -LiteralPath $proxy -Destination $chain;$chained=$true
            Say '  다른 모드의 dinput8.dll을 dinput8_chain.dll로 보존했습니다. 울트라와이드가 그 파일을 이어서 불러옵니다.' "  Another mod's dinput8.dll was kept as dinput8_chain.dll; the ultrawide proxy loads it in turn."
        }
    }
    [void](New-Item -ItemType Directory -Force -Path $uw)
    # record first, so UNINSTALL can take out whatever was copied even if a step below fails
    [ordered]@{product='Rocksmith 2014 ultrawide auto-start';version=$uwBuild.version;installed=(Get-Date).ToString('o');proxySha256=$payloadProxy.ToUpperInvariant();chained=$chained;bundle=('RS2014 Integrated Mod '+$info.version)} | ConvertTo-Json | Set-Content -LiteralPath $uwRecord -Encoding UTF8
    foreach ($f in $uwBuild.files) {
        $dest=Join-Path $game $f.path
        if ($f.path -eq 'ultrawide\ultrawide.ini' -and (Test-Path -LiteralPath $dest)) { Say '  기존 설정(ultrawide\ultrawide.ini)을 유지합니다.' '  The existing settings (ultrawide\ultrawide.ini) are kept.'; continue }
        Copy-Item -LiteralPath (Join-Path $uwPayload $f.path) -Destination $dest -Force
        Unblock-File -LiteralPath $dest -ErrorAction SilentlyContinue
        if ((Hash $dest) -ne $f.sha256.ToLowerInvariant()) { Fail "  복사 확인 실패: $($f.path)" "  Copy check failed: $($f.path)" }
    }
    # Reference values of the system d3d9.dll, taken here outside the game (the game itself never starts a process).
    # Windows shims the first run of a newly seen exe, so a probe counts only when every width slot and >= 110 slots
    # are inside the system d3d9.dll; up to three runs.
    $d3d9=Join-Path $env:windir 'SysWOW64\d3d9.dll';$probeExe=Join-Path $uw 'system_vtable_probe.exe';$probeText=$null
    for ($try=1; $try -le 3 -and -not $probeText; $try++) {
        $text=(& $probeExe | Out-String); if ($LASTEXITCODE -ne 0) { continue }
        $p=$text -replace '"system":"[^"]*",','' | ConvertFrom-Json
        $clean=@(16,17,34,43,81,82,83,84 | Where-Object { -not $p.slots[$_].inSystem }).Count -eq 0 -and @($p.slots | Where-Object { $_.inSystem }).Count -ge 110 -and $p.hwndOffset -gt 0 -and $p.swapTableRva -gt 0 -and $p.swapPresentRva -gt 0
        if ($clean) { $probeText=($text -replace '"system":"[^"]*",','').Trim() }
    }
    if (-not $probeText) {
        [void](UW-Uninstall)   # no half install: the record above lets it take everything back out
        Fail '  그래픽 기준값(system_vtable_probe)을 얻지 못해 울트라와이드를 되돌렸습니다. 그래픽 드라이버를 확인한 뒤 다시 설치하세요.' '  Could not read the graphics reference values (system_vtable_probe); the ultrawide part was taken out again. Check the graphics driver and install again.' 2
    }
    [IO.File]::WriteAllText((Join-Path $uw 'probe.txt'),((Hash $d3d9).ToUpperInvariant()+"`r`n"+$probeText+"`r`n"),[Text.Encoding]::ASCII)
}
function UW-Uninstall {
    if (-not (Test-Path -LiteralPath $uwRecord)) { return 'none' }
    if (-not $uwOn) { Fail '  이 설치본에는 울트라와이드가 없어(파일 목록 없음) 설치되어 있는 울트라와이드는 건드리지 않았습니다. 그것을 설치한 설치본의 UNINSTALL.cmd로 지우세요.' '  This bundle has no ultrawide part (no file list), so the installed ultrawide part was left as it is. Remove it with the UNINSTALL.cmd of the bundle that installed it.' 3 }
    $rec=Get-Content -LiteralPath $uwRecord -Raw | ConvertFrom-Json
    if (Test-Path -LiteralPath $proxy) {
        if ((Hash $proxy) -ne ([string]$rec.proxySha256).ToLowerInvariant()) { Fail '  dinput8.dll이 울트라와이드 설치 때와 다릅니다(다른 모드가 바꾼 것 같습니다). 울트라와이드는 손대지 않았습니다.' '  dinput8.dll differs from the one the ultrawide install put there (another mod changed it?). The ultrawide part was left as it is.' 3 }
        Remove-Item -LiteralPath $proxy -Force
    }
    $keptIni=$false
    foreach ($f in $uwBuild.files) {
        $p=Join-Path $game $f.path
        if (-not (Test-Path -LiteralPath $p)) { continue }
        if ($f.path -eq 'ultrawide\ultrawide.ini' -and (Hash $p) -ne $uwIniDefault) { $keptIni=$true; continue }
        Remove-Item -LiteralPath $p -Force
    }
    foreach ($n in 'probe.txt','installed.json','bank.bin','bank_fullscreen.bin','bank_3440.bin','wall_spec.bin','wall_spec_3440.bin','bank_3440_on5120.bin','wall_spec_3440_on5120.bin','manifest.txt','system_vtable_probe.exe','width_trial_host.dll') {
        $p=Join-Path $uw $n; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
    }
    if ((Test-Path -LiteralPath $uw) -and -not (Get-ChildItem -LiteralPath $uw -Force)) { Remove-Item -LiteralPath $uw -Force }
    if ($rec.chained -and (Test-Path -LiteralPath $chain) -and -not (Test-Path -LiteralPath $proxy)) {
        Move-Item -LiteralPath $chain -Destination $proxy
        Say "  보존해 둔 다른 모드의 dinput8.dll을 원래 이름으로 되돌렸습니다." "  The other mod's dinput8.dll went back to its own name."
    }
    if ($keptIni) { return 'removed-keptini' }
    return 'removed'
}

function Other-Mods {
    $o=@()
    foreach ($n in 'RS_ASIO.dll','RS_ASIO.ini','avrt.dll','D3DX9_42.dll','dinput8_chain.dll','xinput1_3.dll','dxgi.dll') { if (Test-Path -LiteralPath (Join-Path $game $n)) { $o+=$n } }
    if ($dllAbsent) { $h=Hash (G 'd3d9.dll'); if ($h -and -not (KnownLabel $dllSlot.known $h)) { $o+='d3d9.dll' } }
    if (-not $uwOn -and (Test-Path -LiteralPath $proxy) -and -not (Test-Path -LiteralPath $uwRecord)) { $o+='dinput8.dll' }
    return $o
}
# Read only: the ultrawide banks are made for VisualQuality=3, MsaaSamples=4, EnablePostEffects=1 (ultrawide
# 2026.10.27.19-newexe2; EnableDepthOfField 0 and 1 both supported). Other values: some screens may stay 16:9.
function Graphics-Advice {
    $ini=Join-Path $game 'Rocksmith.ini'
    try { $t=[IO.File]::ReadAllText($ini) } catch { return }
    $off=@()
    foreach ($kv in @(@('VisualQuality','3'),@('MsaaSamples','4'),@('EnablePostEffects','1'))) {
        $m=[regex]::Match($t,'(?im)^\s*'+$kv[0]+'\s*=\s*(\S+)\s*$')
        if ($m.Success -and $m.Groups[1].Value -ne $kv[1]) { $off+=('{0}={1}' -f $kv[0],$m.Groups[1].Value) }
    }
    if ($off.Count) {
        Say ('  참고: Rocksmith.ini의 그래픽 설정이 울트라와이드 기준(VisualQuality=3, MsaaSamples=4, EnablePostEffects=1)과 다릅니다: {0}. 일부 화면이 16:9로 남을 수 있습니다. 맞추려면 게임을 끈 뒤 바꾸세요. 설치기는 이 파일을 고치지 않습니다.' -f ($off -join ', ')) ('  Note: the graphics settings in Rocksmith.ini differ from the ultrawide reference (VisualQuality=3, MsaaSamples=4, EnablePostEffects=1): {0}. Some screens may stay 16:9. To match them, close the game first. The installer does not edit this file.' -f ($off -join ', '))
    }
}
function Show-Status($cs,$us) {
    $dllFree=$cs.dll -eq 'absent' -or ($dllAbsent -and $cs.dll -eq 'foreign')
    if ($cs.ours) { Say ("  관객 부분: 설치됨 - {0} Visual Overhaul {1}" -f $info.variant_ko,$info.version) ("  Crowd part: installed - {0}, Visual Overhaul {1}" -f $info.variant_en,$info.version) }
    elseif ($cs.stock -and $dllFree) { Say '  관객 부분: 순정(설치 안 됨)' '  Crowd part: stock game (not installed)' }
    elseif ($cs.unknown.Count -eq 0 -and ($cs.dll -ne 'foreign' -or $dllAbsent)) {
        Say '  관객 부분: 다른 관객 모드 판이 설치되어 있습니다(이 설치본으로 바꿀 수 있음).' '  Crowd part: another build of the crowd mod is installed (this bundle can replace it).'
        foreach ($x in $cs.family) { Note "    $x" }
        if ($cs.dll -eq 'family') { Note ("    d3d9.dll ({0})" -f $cs.dllLabel) }
    } else {
        Say '  관객 부분: 알 수 없는 구성(원본도 이 모드도 아닌 파일이 있음)' '  Crowd part: unknown state (some files are neither the original nor this mod)'
        foreach ($x in ($cs.unknown | Select-Object -First 8)) { Note "    $x" }
        if ($cs.dll -eq 'foreign') { Say '    d3d9.dll: 다른 모드의 파일' '    d3d9.dll: belongs to another mod' }
    }
    if ($cs.userChanged.Count) { Say ('  사용자가 바꾼 설정(지우지 않음): {0}' -f ($cs.userChanged -join ', ')) ('  Settings changed by the user (kept): {0}' -f ($cs.userChanged -join ', ')) }
    $old=@(foreach ($f in @($info.retired)) { if ($f -and (Test-Path -LiteralPath (G $f.path))) { $f.path } })
    if ($old.Count) { Say ('  예전 설치본의 소리 기능 파일이 있습니다(이 판에는 없는 기능, 설치·제거 때 정리): {0}' -f ($old -join ', ')) ('  Sound feature files of an earlier bundle are there (not in this build; install/uninstall tidies them): {0}' -f ($old -join ', ')) }
    $mine=Personal-Files
    if ($mine.Count) { Say ('  개인 파일(이 설치본에는 없음, 설치·제거 때 지우거나 덮어쓰지 않음, 곡 등급 표에는 새 곡만 더함): {0}' -f ($mine -join ', ')) ('  Personal files (not in this bundle; install and uninstall never remove or overwrite them; the song grade table only gets new songs added): {0}' -f ($mine -join ', ')) }
    if ($dllAbsent) { Say '  관객 DLL(d3d9.dll): 이 게임 판용이 아직 없어 이 설치본에 들어 있지 않습니다.' '  Crowd DLL (d3d9.dll): not in this bundle yet (none for this game build so far).' }
    if (-not $uwOn -and -not $us.installed) {
        Say '  울트라와이드: 설치 안 됨(이 게임 판용이 아직 없어 이 설치본에 들어 있지 않음)' '  Ultrawide: not installed (not in this bundle: none for this game build yet)'
    } elseif ($us.installed) {
        Say ("  울트라와이드: 설치됨 {0}{1}" -f $us.version,$(if ($us.chained) { ', 다른 모드 dinput8 연결' } else { '' })) ("  Ultrawide: installed {0}{1}" -f $us.version,$(if ($us.chained) { ', chained to another mod''s dinput8' } else { '' }))
        if (-not $us.proxyOk) { Say '    dinput8.dll이 설치 때와 다릅니다.' '    dinput8.dll differs from the installed one.' }
        if ($us.probeStale) { Say '    Windows의 d3d9.dll이 설치 때와 다릅니다(Windows 업데이트). INSTALL.cmd를 다시 실행하세요.' '    The Windows d3d9.dll changed since the install (Windows Update). Run INSTALL.cmd again.' }
        Graphics-Advice
    } else {
        Say '  울트라와이드: 설치 안 됨' '  Ultrawide: not installed'
        if ($us.keptIni) { Say '    남겨 둔 설정 ultrawide\ultrawide.ini가 있습니다(다시 설치하면 그대로 씀).' '    A kept ultrawide\ultrawide.ini is there (a new install uses it).' }
    }
    $o=Other-Mods
    if ($o.Count) { Say ('  다른 모드 파일(건드리지 않음): {0}' -f ($o -join ', ')) ('  Other mods'' files (never touched): {0}' -f ($o -join ', ')) }
}

# ---------------------------------------------------------------- main
try {
    Note "Game folder / 게임 폴더: $game"
    Note "Log / 기록: $LogFile"
    if ($Action -ne 'Status') {
        $running=@(Get-Process -Name Rocksmith2014 -ErrorAction SilentlyContinue | Where-Object { -not $_.Path -or ((Split-Path $_.Path) -ieq $game) })
        if ($running.Count) { Fail '게임이 실행 중입니다. 게임을 종료한 뒤 다시 실행하세요. 아무것도 바꾸지 않았습니다.' 'The game is running. Close it and run this again. Nothing was changed.' }
    }
    # an older game build (e.g. the 2017 exe): not supported, nothing is read further or changed (every action)
    $oldBuild=KnownLabel $info.exe.old_builds (Hash $exe)
    if ($oldBuild) {
        Say ('이 게임은 지원하지 않는 예전 판입니다(Rocksmith2014.exe: {0}). 이 설치본은 Steam 현재 판(build {1})만 지원합니다. 아무것도 바꾸지 않았습니다.' -f $oldBuild,$info.game_build) ('This game is an older build that is not supported (Rocksmith2014.exe: {0}). This bundle supports only the current Steam build ({1}). Nothing was changed.' -f $oldBuild,$info.game_build)
        Say 'Steam에서 게임을 최신 판으로 업데이트(또는 "게임 파일 무결성 확인")한 뒤 다시 실행하세요. 예전 판에 설치했던 모드는 그때 쓴 설치본의 UNINSTALL.cmd로 지우세요.' 'Update the game to the current build in Steam (or run "Verify integrity of game files"), then run this again. A mod installed on the older build is removed with the UNINSTALL.cmd of the bundle that installed it.'
        Done 3
    }
    Say ('게임 파일 {0}개 확인 중... (1분 정도 걸릴 수 있습니다. 창을 클릭하지 마세요)' -f ($deltas.Count+$runtime.Count+1)) ('Checking {0} game files... (can take a minute; do not click in this window)' -f ($deltas.Count+$runtime.Count+1))
    $cs=Crowd-State
    $us=UW-State

    if ($Action -eq 'Status') {
        Show-Status $cs $us
        if ($uwOn) {
            try { $modes=Display-Modes; $hit=@($uwSizes | Where-Object { $modes -contains $_ }) } catch { $hit=@() }
            if ($hit.Count) { Say ("  이 PC의 화면 모드에 울트라와이드 지원 해상도가 있습니다: {0}" -f ($hit -join ', ')) ("  This PC lists an ultrawide resolution: {0}" -f ($hit -join ', ')) }
            else { Say '  이 PC의 화면 모드에 5120x2160, 3440x1440이 없습니다(울트라와이드는 설치하지 않음).' '  This PC lists neither 5120x2160 nor 3440x1440 (the ultrawide part is not installed).' }
        }
        Done 0
    }

    if ($Action -eq 'Install') {
        # ---- every check first; nothing changes before all of them pass
        # the maker's lyrics test DLLs (patch.json lyrics_test_dlls, notice only: still refused, not replaced)
        if ($cs.dll -eq 'foreign' -and -not $dllAbsent -and (@($info.lyrics_test_dlls) -contains (Hash (G 'd3d9.dll')))) { Fail '게임 폴더의 d3d9.dll이 가사 시험판입니다. 시험판 폴더의 UNINSTALL_LYRICS_TEST.cmd를 먼저 실행한 뒤 다시 설치하세요. 아무것도 바꾸지 않았습니다.' 'The game folder''s d3d9.dll is the lyrics test DLL. Run UNINSTALL_LYRICS_TEST.cmd of the test folder first, then install again. Nothing was changed.' 3 }
        if ($cs.dll -eq 'foreign' -and -not $dllAbsent) { Fail '게임 폴더에 다른 모드의 d3d9.dll이 있습니다. 이 모드는 d3d9.dll을 써야 하므로 설치하지 않았습니다. 아무것도 바꾸지 않았습니다.' 'The game folder has another mod''s d3d9.dll. This mod needs that file name, so nothing was installed or changed.' 3 }
        if ($cs.unknown.Count) {
            $hk='';$he=''
            if (Test-Path -LiteralPath (Join-Path $game 'CrowdModBackup')) { $hk=' (CrowdModBackup 폴더가 있습니다: 예전 관객 패치의 RESTORE.cmd를 먼저 실행하세요.)';$he=' (A CrowdModBackup folder is there: run the RESTORE.cmd of the older crowd patch first.)' }
            Fail ('게임 파일이 원본도 이 모드도 아닙니다(다른 모드 또는 다른 게임 판). 아무것도 바꾸지 않았습니다. 다른 파일: {0}.{1} 다른 모드를 먼저 되돌리거나 Steam의 "게임 파일 무결성 확인" 뒤 다시 시도하세요.' -f (($cs.unknown|Select-Object -First 6) -join ', '),$hk) ('Some game files are neither the originals nor this mod (another mod or another game version). Nothing was changed. Files: {0}.{1} Undo the other mod first, or run Steam''s "Verify integrity of game files", then try again.' -f (($cs.unknown|Select-Object -First 6) -join ', '),$he) 3
        }
        $needBackup=-not (Backup-Valid)
        if ($needBackup -and -not $cs.filesStock) {
            Fail '이전 관객 모드가 설치되어 있는데 원본 백업(HDModBackup)이 없거나 손상되었습니다. 아무것도 바꾸지 않았습니다. Steam의 "게임 파일 무결성 확인" 뒤 다시 설치하세요.' 'An earlier crowd mod is installed but its original backup (HDModBackup) is missing or damaged. Nothing was changed. Run Steam''s "Verify integrity of game files", then install again.' 3
        }
        Say '[1/5] 설치 파일 확인 중...' '[1/5] Checking the install files...'
        foreach ($f in $deltas) { if ((Hash (Join-Path $crowdDir $f.delta)) -ne $f.delta_sha256) { Fail "설치 파일이 손상되었습니다: crowd\$($f.delta). 설치본을 다시 받으세요." "An install file is damaged: crowd\$($f.delta). Get the bundle again." } }
        foreach ($f in $runtime) { if ($f.absent) { continue }; if ((Hash (Join-Path $crowdDir $f.path)) -ne $f.patched) { Fail "설치 파일이 손상되었습니다: crowd\$($f.path)" "An install file is damaged: crowd\$($f.path)" } }
        $hit=@()
        if ($uwOn) {
            foreach ($f in $uwBuild.files) { if ((Hash (Join-Path $uwPayload $f.path)) -ne $f.sha256.ToLowerInvariant()) { Fail "설치 파일이 손상되었습니다: ultrawide\payload\$($f.path)" "An install file is damaged: ultrawide\payload\$($f.path)" } }
            $modes=@();try { $modes=Display-Modes } catch { Say '  화면 모드 목록을 읽지 못했습니다.' '  Could not read the display mode list.' }
            $hit=@($uwSizes | Where-Object { $modes -contains $_ })
        }
        $doUW=$hit.Count -gt 0
        if ($doUW -and (Test-Path -LiteralPath $proxy) -and (Test-Path -LiteralPath $chain)) {
            $cur=Hash $proxy;$prevSha=if (Test-Path -LiteralPath $uwRecord) { ([string](Get-Content -LiteralPath $uwRecord -Raw | ConvertFrom-Json).proxySha256).ToLowerInvariant() } else { '' }
            if ($cur -ne (Hash (Join-Path $uwPayload 'dinput8.dll')) -and $cur -ne $prevSha) { Fail '게임 폴더에 다른 dinput8.dll과 dinput8_chain.dll이 모두 있어 울트라와이드를 연결할 수 없습니다. 아무것도 바꾸지 않았습니다.' 'The game folder already has another dinput8.dll and a dinput8_chain.dll, so the ultrawide part cannot chain them. Nothing was changed.' 3 }
        }
        $toBuild=@($deltas | Where-Object { $cs.files[$_.path] -ne 'ours' })
        $need=300MB;foreach ($f in $toBuild) { $need+=[int64]$f.size };if ($needBackup) { foreach ($f in $deltas) { $need+=[int64]((Get-Item -LiteralPath (G $f.path)).Length) };$need+=(Get-Item -LiteralPath $exe).Length }
        $free=([IO.DriveInfo]::new([IO.Path]::GetPathRoot($game))).AvailableFreeSpace
        if ($free -lt $need) { Fail ('디스크 공간이 부족합니다: {0:N0} MB 필요, {1:N0} MB 남음. 아무것도 바꾸지 않았습니다.' -f ($need/1MB),($free/1MB)) ('Not enough disk space: {0:N0} MB needed, {1:N0} MB free. Nothing was changed.' -f ($need/1MB),($free/1MB)) }

        # ---- crowd part
        if ($cs.ours) {
            Say '[2/5] 관객 부분은 이미 이 판으로 설치되어 있습니다.' '[2/5] The crowd part is already installed with this build.'
            Say '[3/5] 건너뜀' '[3/5] skipped'
        } else {
            if ($needBackup) {
                Say ('[2/5] 원본 백업 중... ({0}개, HDModBackup 폴더)' -f ($deltas.Count+1)) ('[2/5] Backing up the originals... ({0} files, HDModBackup folder)' -f ($deltas.Count+1))
                foreach ($f in $deltas) { $dst=B $f.path;[void](New-Item -ItemType Directory -Path (Split-Path $dst) -Force);Copy-Item -LiteralPath (G $f.path) -Destination $dst -Force }
                if ($cs.exe -eq $info.exe.original) { Copy-Item -LiteralPath $exe -Destination (B 'Rocksmith2014.exe') -Force }
                else { $bytes=[IO.File]::ReadAllBytes($exe);foreach ($e in $info.exe.edits) { $bytes[$e[0]]=[byte]$e[1] };[IO.File]::WriteAllBytes((B 'Rocksmith2014.exe'),$bytes) }
                if (-not (Backup-Valid)) { Fail '원본 백업 확인에 실패했습니다. 게임 파일은 바꾸지 않았습니다.' 'The original backup did not verify. No game file was changed.' }
            } else { Say '[2/5] 원본 백업(HDModBackup)이 이미 있습니다.' '[2/5] The original backup (HDModBackup) is already there.' }
            if (-not $cs.stock) { Say '  다른 관객 모드 판에서 이 판으로 바꿉니다(바뀌는 파일만 원본에서 다시 만듭니다).' '  Replacing another build of the crowd mod (only the files that differ are rebuilt from the originals).' }
            try {
                Say ('[3/5] 새 게임 파일 만드는 중... ({0}개)' -f $toBuild.Count) ('[3/5] Building the new game files... ({0})' -f $toBuild.Count)
                foreach ($f in $toBuild) {
                    Note ("  {0} ({1} MB)" -f $f.path,[int]($f.size/1MB))
                    $tmp=(G $f.path)+'.rsmod.tmp'
                    Apply-Delta (Join-Path $crowdDir $f.delta) (B $f.path) $tmp
                    if ((Hash $tmp) -ne $f.patched) { Remove-Item -LiteralPath $tmp -Force;Fail "  결과 확인 실패: $($f.path)" "  Result check failed: $($f.path)" }
                    Move-Item -LiteralPath $tmp -Destination (G $f.path) -Force
                }
                if ((Hash $exe) -ne $info.exe.patched) {
                    $bytes=[IO.File]::ReadAllBytes((B 'Rocksmith2014.exe'))
                    foreach ($e in $info.exe.edits) { if ($bytes[$e[0]] -ne $e[1]) { Fail '  실행 파일 형식이 예상과 다릅니다.' '  The game exe is not the expected one.' };$bytes[$e[0]]=[byte]$e[2] }
                    $tmp=$exe+'.rsmod.tmp';[IO.File]::WriteAllBytes($tmp,$bytes)
                    if ((Hash $tmp) -ne $info.exe.patched) { Remove-Item -LiteralPath $tmp -Force;Fail '  실행 파일 4GB 설정 확인 실패' '  The 4 GB setting of the exe did not verify.' }
                    Move-Item -LiteralPath $tmp -Destination $exe -Force
                }
                if (@($info.exe.edits).Count) { Say '  실행 파일 4GB 설정 완료' '  Game exe 4 GB flag set' } else { Say '  실행 파일은 바꾸지 않습니다.' '  The game exe is not changed.' }
                $keptUser=@()
                foreach ($f in $runtime) {
                    $dst=G $f.path;$h=Hash $dst
                    if ($f.absent) {
                        if ($h -and (Runtime-Ours $f $h)) { Remove-Item -LiteralPath $dst -Force; Say ("  예전 판용 관객 DLL을 지웠습니다({0}): 이 게임 판에서는 동작하지 않습니다." -f (KnownLabel $f.known $h)) ("  Removed the crowd DLL for the older game build ({0}); it does not work with this build." -f (KnownLabel $f.known $h)) }
                        continue
                    }
                    if ($f.kind -eq 'user' -and $h -and -not (Runtime-Ours $f $h)) { $keptUser+=$f.path; continue }
                    [void](New-Item -ItemType Directory -Force -Path (Split-Path $dst))   # runtime files in a subfolder (crowd_fonts\)
                    $tmp=$dst+'.rsmod.tmp'
                    Copy-Item -LiteralPath (Join-Path $crowdDir $f.path) -Destination $tmp -Force
                    Unblock-File -LiteralPath $tmp -ErrorAction SilentlyContinue
                    if ((Hash $tmp) -ne $f.patched) { Remove-Item -LiteralPath $tmp -Force;Fail "  복사 확인 실패: $($f.path)" "  Copy check failed: $($f.path)" }
                    Move-Item -LiteralPath $tmp -Destination $dst -Force
                }
                # a crowd DLL turned off by tools\CROWD_DLL_OFF.cmd would come back over this one: drop it
                Remove-OffDll
                if ($keptUser.Count) { Say ('  사용자가 바꾼 설정은 그대로 둡니다: {0}' -f ($keptUser -join ', ')) ('  Settings changed by the user are kept: {0}' -f ($keptUser -join ', ')) }
                if (-not (Crowd-State).ours) { Fail '  설치 후 확인 실패' '  The check after the install failed' }
            } catch {
                Say ("오류: {0}" -f $_.Exception.Message) ''
                Say '원본으로 되돌립니다...' 'Putting the originals back...'
                Restore-Game
                [void](Remove-Runtime)
                Fail '설치하지 못했습니다. 게임 파일은 원본으로 되돌렸습니다(원본 백업은 HDModBackup에 남아 있음).' 'The install failed. The game files are back to the originals (the backup stays in HDModBackup).'
            }
            Say '  관객 부분 설치 완료' '  Crowd part installed'
        }

        Remove-Retired
        # ---- ultrawide part
        $uwResult=0
        if ($doUW) {
            Say ("[4/5] 울트라와이드 {0} 설치 중... (이 PC의 화면 모드: {1})" -f $uwBuild.version,($hit -join ', ')) ("[4/5] Installing ultrawide {0}... (display modes on this PC: {1})" -f $uwBuild.version,($hit -join ', '))
            try { UW-Install; Say '  울트라와이드 설치 완료(그래픽 기준값 기록함)' '  Ultrawide installed (graphics reference values recorded)' }
            catch { Say $_.Exception.Message ''; Say '  관객 부분은 설치되어 있습니다. 울트라와이드만 설치하지 못했습니다. INSTALL.cmd를 다시 실행하거나 UNINSTALL.cmd로 모두 되돌릴 수 있습니다.' '  The crowd part is installed; only the ultrawide part failed. Run INSTALL.cmd again, or UNINSTALL.cmd to undo everything.'; $uwResult=2 }
        } elseif (-not $uwOn) {
            Say ('[4/5] 울트라와이드 건너뜀: 이 게임 판(build {0})용 울트라와이드가 아직 없어 이 설치본에 들어 있지 않습니다. dinput8.dll을 넣지 않았습니다.' -f $info.game_build) ('[4/5] Ultrawide skipped: not in this bundle yet (none for game build {0} so far). No dinput8.dll was added.' -f $info.game_build)
            if ($us.installed) { Say '  이미 설치되어 있던 울트라와이드는 그대로 둡니다.' '  An ultrawide install that was already there is left as it is.' }
        } else {
            Say '[4/5] 울트라와이드 건너뜀: 이 PC의 화면 모드 목록에 5120x2160, 3440x1440이 없습니다(16:9 화면에서는 필요 없음). dinput8.dll을 넣지 않았습니다.' '[4/5] Ultrawide skipped: this PC lists neither 5120x2160 nor 3440x1440 (not needed on a 16:9 screen). No dinput8.dll was added.'
            if ($us.installed) { Say '  이미 설치되어 있던 울트라와이드는 그대로 둡니다(UNINSTALL.cmd가 지웁니다).' '  An ultrawide install that was already there is left as it is (UNINSTALL.cmd removes it).' }
        }
        Say '[5/5] 최종 확인' '[5/5] Final check'
        Show-Status (Crowd-State) (UW-State)
        Song-Table
        if ($uwResult) { Done $uwResult }
        Say '설치를 마쳤습니다. Steam에서 게임을 켜면 됩니다.' 'Install finished. Start the game from Steam.'
        if ($doUW) { Say '울트라와이드는 게임 화면이 뜨고 약 10초 안에 적용됩니다. 설치 직후 첫 실행에서 적용되지 않으면 게임을 한 번 더 켜세요.' 'Ultrawide turns on within about 10 s after the game window appears. If the first start after the install does not apply it, start the game once more.' }
        Done 0
    }

    if ($Action -eq 'Uninstall') {
        $code=0
        Say '[1/2] 울트라와이드 제거' '[1/2] Removing the ultrawide part'
        try {
            $r=UW-Uninstall
            if ($r -eq 'none') {
                if ($us.keptIni) { Say '  설치되어 있지 않습니다(남겨 둔 ultrawide.ini만 있음).' '  Not installed (only a kept ultrawide.ini).' }
                else { Say '  설치되어 있지 않습니다.' '  Not installed.' }
            } else {
                Say '  제거했습니다.' '  Removed.'
                if ($r -eq 'removed-keptini') { Say '  바꾼 설정 ultrawide\ultrawide.ini는 남겨 두었습니다.' '  The changed ultrawide\ultrawide.ini was kept.' }
            }
        } catch { Say $_.Exception.Message ''; $code=3 }
        Say '[2/2] 관객 부분 되돌리기' '[2/2] Undoing the crowd part'
        if ($cs.filesStock -and $cs.exe -eq $info.exe.original) {
            Say '  게임 파일은 이미 원본입니다.' '  The game files are already the originals.'
            $kept=Remove-Runtime
            if ((Test-Path -LiteralPath $backup) -and (Backup-Valid)) { Remove-Item -LiteralPath $backup -Recurse -Force }
        } elseif (-not (Backup-Valid)) {
            Say '  원본 백업(HDModBackup)이 없거나 손상되어 게임 파일을 되돌리지 않았습니다. Steam의 "게임 파일 무결성 확인"을 실행하세요.' '  The original backup (HDModBackup) is missing or damaged, so the game files were not restored. Run Steam''s "Verify integrity of game files".'
            $kept=Remove-Runtime
            Remove-Retired
            Done 1
        } else {
            if ($cs.unknown.Count) { Say ('  원본도 이 모드도 아닌 파일이 있습니다. 원본 백업으로 되돌립니다: {0}' -f ($cs.unknown -join ', ')) ('  Some files are neither the originals nor this mod; they are restored from the backup too: {0}' -f ($cs.unknown -join ', ')) }
            Say '  원본 파일 되돌리는 중...' '  Restoring the original files...'
            Restore-Game
            $kept=Remove-Runtime
            $after=Crowd-State
            if (-not ($after.stock -and $after.exe -eq $info.exe.original)) { Fail '  되돌린 뒤 확인에 실패했습니다. 원본 백업은 그대로 두었습니다.' '  The check after restoring failed. The backup was left in place.' }
            Remove-Item -LiteralPath $backup -Recurse -Force
            Say '  순정 상태로 되돌렸습니다.' '  Back to the stock game.'
        }
        Remove-Retired
        if ($kept.Count) { Say ('  사용자가 바꾼 설정은 남겨 두었습니다: {0}' -f ($kept -join ', ')) ('  Settings changed by the user were kept: {0}' -f ($kept -join ', ')) }
        $songFiles=@($songTableFiles | Where-Object { Test-Path -LiteralPath (G $_) })
        if ($songFiles.Count) { Say ('  곡 등급 표와 덮어쓰기 파일은 남겼습니다(필요 없으면 직접 지우세요): {0}' -f ($songFiles -join ', ')) ('  The song grade table and override file were kept (delete them yourself if not needed): {0}' -f ($songFiles -join ', ')) }
        foreach ($n in (@($info.personal)+@('crowd_tone_edit.csv','crowd_input_gain.ini','crowd_excite_log.ini') | Where-Object { $_ -and $songTableFiles -notcontains $_ } | Select-Object -Unique)) { if (Test-Path -LiteralPath (G $n)) { Say "  사용자 설정 $n 은 남겨 두었습니다." "  User setting $n was kept." } }
        $o=Other-Mods
        if ($o.Count) { Say ('  다른 모드 파일은 건드리지 않았습니다: {0}' -f ($o -join ', ')) ('  Other mods'' files were not touched: {0}' -f ($o -join ', ')) }
        if ($code) { Done $code }
        Say '제거를 마쳤습니다.' 'Uninstall finished.'
        Done 0
    }
} catch {
    Say $_.Exception.Message ''
    $c=1; if ($_.Exception.Data.Contains('code')) { $c=[int]$_.Exception.Data['code'] }
    Say '실패했습니다.' 'Failed.'
    Done $c
}
