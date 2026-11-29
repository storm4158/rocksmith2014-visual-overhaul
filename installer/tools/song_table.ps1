param(
    # Rocksmith 2014 folder; found through Steam when omitted.
    [string]$GameDir='',
    # Make every row again from the song files (the override file still wins). Default: rows already in the table stay
    # as they are (hand edits included) and only songs that are not in it yet are added.
    [switch]$Rebuild,
    # Tests: the table to write (default <game>\crowd_song_energy.csv) and the override file to read
    # (default <game>\crowd_song_energy_override.csv).
    [string]$OutFile='',
    [string]$OverrideFile='',
    # Where the previous table is kept (default %LOCALAPPDATA%\RS2014IntegratedMod\song_table_backup).
    [string]$BackupDir='',
    # Log file (default %LOCALAPPDATA%\RS2014IntegratedMod\logs\song_table_<time>.log).
    [string]$LogFile='',
    [switch]$NoPause,
    [switch]$Elevated
)
# Song grade table for the crowd DLL (Rocksmith 2014 Visual Overhaul; VENUE_PLAN.md section 9, distribution prototype
# 2026-11-29). Reads every song file of the game (songs.psarc, dlc\ and its subfolders: official songs, RS1 import,
# DLC, CDLC) and writes <game>\crowd_song_energy.csv (key,song_key,grade,laser_2,laser_4,laser_6), which the crowd DLL
# reads at every song load: grade 1/2/3 sets the crowd's excitement, sound and beam strength; laser_2 / laser_6 the
# song times at which 2 / all 6 lasers come on.
#   grade  the rule of the maker's tools\song_energy.py (manifests: tempo, notes per second, driven / acoustic tones)
#   lasers the rule of tools\song_lights_gen.py (option 1): laser_2 = the first beat, laser_6 = the first chorus
#          (else the first high section), from the arrangement xml (CDLC) or the arrangement chart (.sng)
# Song files are only read. The only file written in the game folder is crowd_song_energy.csv (whole file first, then
# swapped in); the previous one is copied to the backup folder. Needs only Windows PowerShell 5.1 / .NET Framework 4.
# Every message is shown in Korean, then English. This file is UTF-8 with BOM (needed by Windows PowerShell 5.1).
$ErrorActionPreference='Stop'
$here=Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8=New-Object Text.UTF8Encoding($false)
if (-not $LogFile) {
    $logDir=Join-Path $env:LOCALAPPDATA 'RS2014IntegratedMod\logs'
    try { [void](New-Item -ItemType Directory -Force -Path $logDir) } catch {}
    $LogFile=Join-Path $logDir ('song_table_{0}.log' -f (Get-Date).ToString('yyyyMMdd_HHmmss'))
}
function Log-Line([string]$t) { try { [IO.File]::AppendAllText($LogFile,$t+"`r`n",(New-Object Text.UTF8Encoding($true))) } catch {} }
function Say([string]$ko,[string]$en) { if ($ko) { Write-Host $ko; Log-Line $ko }; if ($en) { Write-Host $en; Log-Line $en } }
function Note([string]$t) { Write-Host $t; Log-Line $t }
function Done([int]$code) {
    Log-Line ("exit $code")
    if (-not $NoPause) { Write-Host ''; [void](Read-Host 'Enter 키를 누르면 창이 닫힙니다 / Press Enter to close') }
    exit $code
}
function Writable([string]$dir) {
    try { $probe=Join-Path $dir ('.rsmod_write_'+[Guid]::NewGuid().ToString('N'));[IO.File]::WriteAllText($probe,'');Remove-Item -LiteralPath $probe -Force;return $true } catch { return $false }
}
$findGame=Join-Path $here 'find_game.ps1'
if (Test-Path -LiteralPath $findGame) { . $findGame } else {
    function Find-Game { return 'C:\Program Files (x86)\Steam\steamapps\common\Rocksmith2014' }
}

try {
    Note ("song_table  {0}  PowerShell {1}  .NET {2}" -f (Get-Date -Format s),$PSVersionTable.PSVersion,[Environment]::Version)
    if ($GameDir) { $GameDir=$GameDir.Trim('"',' ').TrimEnd('\') }
    if (-not $GameDir) { $GameDir=Find-Game }
    if (-not (Test-Path -LiteralPath (Join-Path $GameDir 'Rocksmith2014.exe'))) { Say "게임 폴더가 아닙니다(Rocksmith2014.exe 없음): $GameDir" "Not a game folder (no Rocksmith2014.exe): $GameDir"; Done 1 }
    $game=(Resolve-Path -LiteralPath $GameDir).ProviderPath.TrimEnd('\')
    if (-not $OutFile) { $OutFile=Join-Path $game 'crowd_song_energy.csv' }
    if (-not $OverrideFile) { $OverrideFile=Join-Path $game 'crowd_song_energy_override.csv' }
    if (-not $BackupDir) { $BackupDir=Join-Path $env:LOCALAPPDATA 'RS2014IntegratedMod\song_table_backup' }
    $outDir=Split-Path -Parent $OutFile
    Note "game: $game"
    Note "table: $OutFile"

    # Program Files may need administrator rights for the one file
    if (-not (Writable $outDir)) {
        if ($Elevated) { Say "표를 쓸 수 없습니다(쓰기 권한 없음): $outDir" "Cannot write the table (no write access): $outDir"; Done 1 }
        Say '게임 폴더에 쓰려면 관리자 권한이 필요합니다. 관리자 창에서 계속합니다(Windows가 허용할지 묻습니다).' 'Writing to the game folder needs administrator rights. Continuing in an administrator window (Windows will ask).'
        $a=@('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$MyInvocation.MyCommand.Path+'"'),'-GameDir',('"'+$game+'"'),'-Elevated','-LogFile',('"'+$LogFile+'"'))
        if ($Rebuild) { $a+='-Rebuild' }
        try { $child=Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList $a; exit $child.ExitCode }
        catch { Say '관리자 권한을 받지 못했습니다. 아무것도 바꾸지 않았습니다.' 'Administrator rights were not granted. Nothing was changed.'; Done 1 }
    }

    Add-Type -Path (Join-Path $here 'song_table_core.cs'),(Join-Path $here 'song_table_scan.cs') -ReferencedAssemblies System.Web.Extensions,System.Xml,System.Core,System.Numerics

    # ---- merge with the table already there
    $cols='key','song_key','grade','laser_2','laser_4','laser_6'
    $rows=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    $known=New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $old=$null; $kept=0; $added=0
    if (Test-Path -LiteralPath $OutFile) { $old=[IO.File]::ReadAllText($OutFile) }
    if ($old -ne $null -and -not $Rebuild) {
        $lines=$old.TrimStart([char]0xFEFF) -split "`r?`n"
        $head=@($lines[0].Split(',') | ForEach-Object { $_.Trim(' ','"').ToLowerInvariant() })
        $ki=[array]::IndexOf($head,'key'); $si=[array]::IndexOf($head,'song_key'); $gi=[array]::IndexOf($head,'grade')
        if (($ki -lt 0 -and $si -lt 0) -or $gi -lt 0) {
            Say '  지금 표의 첫 줄(열 이름)을 알아볼 수 없어 새로 만듭니다(이전 표는 백업).' '  The current table''s header is not readable; making a new one (the old one is backed up).'
        } else {
            foreach ($l in ($lines | Select-Object -Skip 1)) {
                if (-not $l.Trim() -or $l.StartsWith('#') -or $l.StartsWith(';')) { continue }
                $c=$l.Split(',')
                $v=@{}
                for ($j=0; $j -lt $head.Count; $j++) { $v[$head[$j]]=if ($j -lt $c.Count) { $c[$j].Trim() } else { '' } }
                $k=if ($ki -ge 0 -and $v['key']) { $v['key'] } else { $v['song_key'] }
                if (-not $k) { continue }
                if (-not $v['song_key']) { $v['song_key']=$k }
                if (-not $v['key']) { $v['key']=$k }
                $rows[$k]=[pscustomobject]@{ key=$v['key']; song_key=$v['song_key']; grade=$v['grade']; laser_2=$v['laser_2']; laser_4=$v['laser_4']; laser_6=$v['laser_6'] }
                [void]$known.Add($v['key']); [void]$known.Add($v['song_key']); $kept++
            }
        }
    }

    # ---- read every song file (read only)
    $dlc=Join-Path $game 'dlc'
    $files=@()
    if (Test-Path -LiteralPath $dlc) { $files+=@(Get-ChildItem -LiteralPath $dlc -Filter *.psarc -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object FullName) }
    $songs=Join-Path $game 'songs.psarc'
    if (Test-Path -LiteralPath $songs) { $files+=$songs }
    $files=[string[]]$files
    [Array]::Sort($files,[Comparison[string]]{ param($x,$y) $c=[RsSongTable.Scanner]::NtfsCompare([IO.Path]::GetFileNameWithoutExtension($x),[IO.Path]::GetFileNameWithoutExtension($y)); if ($c) { $c } else { [string]::CompareOrdinal($x,$y) } })
    Say ("곡 파일 {0}개를 읽습니다(읽기만 합니다). 곡이 많으면 몇 분 걸립니다." -f $files.Count) ("Reading {0} song files (read only). This takes a few minutes with many songs." -f $files.Count)
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $res=New-Object RsSongTable.ScanResult
    if ($known.Count) { $res.Known=$known }     # update: a file holding only songs of the table is not read further
    $i=0
    foreach ($f in $files) {
        [RsSongTable.Scanner]::ScanFile($f,$res); $i++
        if ($i % 100 -eq 0 -or $i -eq $files.Count) { Write-Progress -Activity 'crowd_song_energy.csv' -Status ("{0}/{1}" -f $i,$files.Count) -PercentComplete (100*$i/[math]::Max($files.Count,1)) }
    }
    Write-Progress -Activity 'crowd_song_energy.csv' -Completed
    $noTempo=0
    $auto=[RsSongTable.Scanner]::Rows($res,[ref]$noTempo)
    Note ("read {0}/{1} files ({8} only songs already in the table), {2} manifests, {3} songs ({4:n0} s); laser steps from xml {5}, sng {6}, none {7}" -f $res.FilesRead,$res.Files,$res.Manifests,$auto.Count,$sw.Elapsed.TotalSeconds,
        @($auto | Where-Object Src -eq 'xml').Count,@($auto | Where-Object Src -eq 'sng').Count,@($auto | Where-Object { $_.Src -ne 'xml' -and $_.Src -ne 'sng' }).Count,$res.FilesSkipped)
    foreach ($p in $res.Problems) { Log-Line ("problem`t"+$p) }
    if ($res.Problems.Count) { Say ("  읽지 못한 부분 {0}건(로그에 목록): 그 곡은 표에 없거나 기본 레이저 시점입니다." -f $res.Problems.Count) ("  {0} parts could not be read (listed in the log): those songs are left out or keep the default laser timing." -f $res.Problems.Count) }

    foreach ($r in $auto) {
        if ($known.Contains($r.Key) -or ($r.SongKey -and $known.Contains($r.SongKey))) { continue }
        $rows[$r.Key]=[pscustomobject]@{ key=$r.Key; song_key=$r.SongKey; grade=$r.Grade; laser_2=$r.L2; laser_4=$r.L4; laser_6=$r.L6 }
        $added++
    }

    # ---- the player's own values: crowd_song_energy_override.csv (key,grade[,laser_2,laser_4,laser_6]; blank = as
    # made, "-" = blank; key = the table's key or song_key; lines starting with # are notes)
    $over=0
    if (Test-Path -LiteralPath $OverrideFile) {
        $ol=@([IO.File]::ReadAllText($OverrideFile).TrimStart([char]0xFEFF) -split "`r?`n" | Where-Object { $_.Trim() -and -not $_.TrimStart().StartsWith('#') })
        if ($ol.Count) {
            $oh=@($ol[0].Split(',') | ForEach-Object { $_.Trim(' ','"').ToLowerInvariant() })
            if ([array]::IndexOf($oh,'key') -lt 0) { Say "  덮어쓰기 파일의 첫 줄에 key 열이 없어 쓰지 않았습니다: $OverrideFile" "  The override file has no key column in its first line; not used: $OverrideFile" }
            else {
                foreach ($l in ($ol | Select-Object -Skip 1)) {
                    $c=$l.Split(','); $v=@{}
                    for ($j=0; $j -lt $oh.Count; $j++) { $v[$oh[$j]]=if ($j -lt $c.Count) { $c[$j].Trim(' ','"') } else { '' } }
                    $k=$v['key']; if (-not $k) { continue }
                    $row=$null
                    if ($rows.ContainsKey($k)) { $row=$rows[$k] } else { $row=@($rows.Values | Where-Object { $_.song_key -eq $k }) | Select-Object -First 1 }
                    if (-not $row) { $row=[pscustomobject]@{ key=$k.ToLowerInvariant(); song_key=$k.ToLowerInvariant(); grade='2'; laser_2='0.000'; laser_4=''; laser_6='' }; $rows[$row.key]=$row }
                    $hit=$false
                    if ($v['grade'] -match '^[123]$') { $row.grade=$v['grade']; $hit=$true }
                    foreach ($n in 'laser_2','laser_4','laser_6') {
                        $x=$v[$n]
                        if ($x -eq '-') { $row.$n=''; $hit=$true }
                        elseif ($x -match '^\d+(\.\d+)?$') { $row.$n=[RsSongTable.Num]::Fmt3([double]::Parse($x,[Globalization.CultureInfo]::InvariantCulture)); $hit=$true }
                    }
                    if ($hit) { $over++ }
                }
            }
        }
    }

    # ---- write (only when it changed): the old table to the backup folder, the new one whole, then swapped in
    $keys=[string[]]@($rows.Keys); [Array]::Sort($keys,[StringComparer]::Ordinal)
    $sb=New-Object Text.StringBuilder
    [void]$sb.Append(($cols -join ',')+"`n")
    $g=@{ '1'=0; '2'=0; '3'=0 }
    foreach ($k in $keys) { $r=$rows[$k]; [void]$sb.Append(("{0},{1},{2},{3},{4},{5}`n" -f $r.key,$r.song_key,$r.grade,$r.laser_2,$r.laser_4,$r.laser_6)); if ($g.ContainsKey([string]$r.grade)) { $g[[string]$r.grade]++ } }
    $new=$sb.ToString()
    Note ("rows {0} (grade 1/2/3: {1}/{2}/{3}); kept {4}, added {5}, override {6}, songs without tempo left out {7}" -f $keys.Count,$g['1'],$g['2'],$g['3'],$kept,$added,$over,$noTempo)
    if ($old -ne $null -and $old -eq $new) {
        Say ("표가 이미 최신입니다(곡 {0}개, 바꾸지 않음)." -f $keys.Count) ("The table is up to date ({0} songs, not changed)." -f $keys.Count)
        Done 0
    }
    if (Test-Path -LiteralPath $OutFile) {
        [void](New-Item -ItemType Directory -Force -Path $BackupDir)
        $stamp=(Get-Date).ToString('yyyyMMdd_HHmmss_fff'); $n=0
        do { $bk=Join-Path $BackupDir ('crowd_song_energy_{0}{1}.csv' -f $stamp,$(if ($n) { "_$n" } else { '' })); $n++ } while (Test-Path -LiteralPath $bk)
        Copy-Item -LiteralPath $OutFile -Destination $bk
        Note "backup: $bk"
    }
    $tmp=$OutFile+'.tmp'
    [IO.File]::WriteAllText($tmp,$new,$utf8)
    try {
        if (Test-Path -LiteralPath $OutFile) { [IO.File]::Replace($tmp,$OutFile,[NullString]::Value) } else { [IO.File]::Move($tmp,$OutFile) }
    } catch {   # a file system without replace: plain copy over the old one
        Copy-Item -LiteralPath $tmp -Destination $OutFile -Force
        Remove-Item -LiteralPath $tmp -Force
    }
    if ([IO.File]::ReadAllText($OutFile) -ne $new) { Say '표를 쓴 뒤 다시 읽은 내용이 다릅니다.' 'The table read back differs from what was written.'; Done 1 }
    Say ("곡 등급 표를 저장했습니다: 곡 {0}개(새로 넣은 곡 {1}개, 1등급 {2} / 2등급 {3} / 3등급 {4}). 게임이 켜져 있어도 다음 곡부터 적용됩니다." -f $keys.Count,$added,$g['1'],$g['2'],$g['3']) `
        ("Saved the song grade table: {0} songs ({1} new; grade 1 {2} / 2 {3} / 3 {4}). With the game running it applies from the next song." -f $keys.Count,$added,$g['1'],$g['2'],$g['3'])
    Done 0
} catch {
    Say ("오류: {0}" -f $_.Exception.Message) ("Error: {0}" -f $_.Exception.Message)
    Log-Line ($_ | Out-String)
    Done 1
}
