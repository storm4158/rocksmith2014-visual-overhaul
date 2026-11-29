param([ValidateSet('On','Off','Status')][string]$Action='Status',[string]$GameDir='',[switch]$NoPause)
# Crowd mod detail log for game tests: On writes <game>\crowd_excite_log.ini ("excite_log=1"), which makes the crowd
# d3d9.dll write its analysis logs under <game>\CrowdModLogs; Off removes that file. Refuses while the game is running.
# Messages: Korean line, then English line. UTF-8 with BOM (Windows PowerShell 5.1).
$ErrorActionPreference='Stop'
if(-not $GameDir){ . (Join-Path $PSScriptRoot 'find_game.ps1'); $GameDir=Find-Game }
function Say([string]$ko,[string]$en){ Write-Host $ko; Write-Host $en }
function Done([int]$c){ if(-not $NoPause){ [void](Read-Host 'Enter 키를 누르면 닫힙니다 / Press Enter to close') }; exit $c }
$ini=Join-Path $GameDir 'crowd_excite_log.ini'
$text="; Crowd mod: detail log for game tests (crowd and light analysis). Removed by DETAIL_LOG_OFF.cmd.`r`nexcite_log=1`r`n"
$writable=try{ $t=Join-Path $GameDir ('.w'+[Guid]::NewGuid().ToString('N'));[IO.File]::WriteAllText($t,'');Remove-Item -LiteralPath $t;$true }catch{ $false }
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if($Action -ne 'Status' -and -not $admin -and -not $writable){
    $p=Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$MyInvocation.MyCommand.Path+'"'),'-Action',$Action,'-GameDir',('"'+$GameDir+'"'))
    exit $p.ExitCode
}
try {
    if(-not (Test-Path -LiteralPath (Join-Path $GameDir 'Rocksmith2014.exe'))){ throw ("게임 폴더가 아닙니다: $GameDir`nNot a game folder: $GameDir") }
    $on=(Test-Path -LiteralPath $ini) -and ((Get-Content -LiteralPath $ini -Raw) -match '(?m)^\s*excite_log\s*=\s*1\s*$')
    if($Action -eq 'Status'){ if($on){ Say '상태: 상세 로그 켜짐' 'State: detail log on' } else { Say '상태: 상세 로그 꺼짐' 'State: detail log off' }; Done 0 }
    if(Get-Process -Name Rocksmith2014 -ErrorAction SilentlyContinue){ throw "게임을 먼저 종료하세요.`nClose the game first." }
    if($Action -eq 'On'){
        [IO.File]::WriteAllText($ini,$text,(New-Object Text.UTF8Encoding($false)))
        Say '상세 로그 켜짐: 다음 게임 실행부터 CrowdModLogs 폴더에 분석 로그가 남습니다.' 'Detail log on: from the next game start, analysis logs go to the CrowdModLogs folder.'
        Done 0
    }
    if(Test-Path -LiteralPath $ini){ Remove-Item -LiteralPath $ini -Force }
    Say '상세 로그 꺼짐.' 'Detail log off.'
    Done 0
} catch { Write-Host ('실패 / Failed: '+$_.Exception.Message); Done 1 }
