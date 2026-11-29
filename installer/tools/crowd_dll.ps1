param([ValidateSet('On','Off','Status')][string]$Action='Status',[string]$GameDir='',[switch]$NoPause)
# Crowd DLL off/on for comparison tests: Off moves <game>\d3d9.dll (the crowd runtime) to <game>\CrowdDllOff\d3d9.dll
# with its SHA-256; On moves the same file back after checking that hash. Nothing else is touched. While it is off,
# STATUS.cmd shows the crowd part as not complete: turn it on again before STATUS, UNINSTALL or INSTALL.
# Messages: Korean line, then English line. UTF-8 with BOM (Windows PowerShell 5.1).
$ErrorActionPreference='Stop'
if(-not $GameDir){ . (Join-Path $PSScriptRoot 'find_game.ps1'); $GameDir=Find-Game }
function Say([string]$ko,[string]$en){ Write-Host $ko; Write-Host $en }
function Done([int]$c){ if(-not $NoPause){ [void](Read-Host 'Enter 키를 누르면 닫힙니다 / Press Enter to close') }; exit $c }
function Fail([string]$ko,[string]$en){ throw ($ko+"`n"+$en) }
$dll=Join-Path $GameDir 'd3d9.dll'
$dir=Join-Path $GameDir 'CrowdDllOff'
$kept=Join-Path $dir 'd3d9.dll'
$shaFile=Join-Path $dir 'd3d9.sha256'
$writable=try{ $t=Join-Path $GameDir ('.w'+[Guid]::NewGuid().ToString('N'));[IO.File]::WriteAllText($t,'');Remove-Item -LiteralPath $t;$true }catch{ $false }
$admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if($Action -ne 'Status' -and -not $admin -and -not $writable){
    $p=Start-Process powershell.exe -Verb RunAs -Wait -PassThru -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"'+$MyInvocation.MyCommand.Path+'"'),'-Action',$Action,'-GameDir',('"'+$GameDir+'"'))
    exit $p.ExitCode
}
function Sha([string]$p){ (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
try {
    if(-not (Test-Path -LiteralPath (Join-Path $GameDir 'Rocksmith2014.exe'))){ Fail "게임 폴더가 아닙니다: $GameDir" "Not a game folder: $GameDir" }
    $hasDll=Test-Path -LiteralPath $dll
    $hasKept=Test-Path -LiteralPath $kept
    if($Action -eq 'Status'){
        if($hasDll -and -not $hasKept){ $h=(Sha $dll).Substring(0,8); Say "상태: 관객 DLL 켜짐 (d3d9.dll $h)" "State: crowd DLL on (d3d9.dll $h)" }
        elseif($hasKept -and -not $hasDll){ $h=(Sha $kept).Substring(0,8); Say "상태: 관객 DLL 꺼짐 (CrowdDllOff\d3d9.dll $h). 시험 뒤 CROWD_DLL_ON.cmd" "State: crowd DLL off (CrowdDllOff\d3d9.dll $h). Run CROWD_DLL_ON.cmd after the test" }
        elseif($hasKept -and $hasDll){ Say '상태: 알 수 없음 (d3d9.dll과 CrowdDllOff\d3d9.dll이 둘 다 있습니다)' 'State: unknown (both d3d9.dll and CrowdDllOff\d3d9.dll exist)' }
        else { Say '상태: 관객 DLL 없음 (Rocksmith 2014 Visual Overhaul이 설치되어 있지 않습니다)' 'State: no crowd DLL (Rocksmith 2014 Visual Overhaul is not installed)' }
        Done 0
    }
    if(Get-Process -Name Rocksmith2014 -ErrorAction SilentlyContinue){ Fail '게임을 먼저 종료하세요.' 'Close the game first.' }
    if($Action -eq 'Off'){
        if($hasKept){ Fail '이미 꺼져 있습니다. 켜려면 CROWD_DLL_ON.cmd' 'Already off. CROWD_DLL_ON.cmd turns it on.' }
        if(-not $hasDll){ Fail '게임 폴더에 d3d9.dll이 없습니다(Rocksmith 2014 Visual Overhaul이 설치되어 있지 않습니다).' 'No d3d9.dll in the game folder (Rocksmith 2014 Visual Overhaul is not installed).' }
        $sha=Sha $dll
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        [IO.File]::WriteAllText($shaFile,$sha,(New-Object Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $dll -Destination $kept
        if((Sha $kept) -ne $sha){ Move-Item -LiteralPath $kept -Destination $dll; Fail '옮긴 파일 확인 실패. 원래대로 두었습니다.' 'The moved file did not verify; it was put back.' }
        Say ('관객 DLL 꺼짐 (d3d9.dll '+$sha.Substring(0,8)+' 보관). 다음 게임 실행은 관객 모드 코드 없이 뜹니다.') ('Crowd DLL off (d3d9.dll '+$sha.Substring(0,8)+' kept). The next game start runs without the crowd mod code.')
        Say '시험이 끝나면 CROWD_DLL_ON.cmd를 실행하세요. 꺼진 동안 STATUS/UNINSTALL/INSTALL은 쓰지 마세요.' 'Run CROWD_DLL_ON.cmd after the test. Do not use STATUS/UNINSTALL/INSTALL while it is off.'
        Done 0
    }
    if(-not $hasKept){ Fail '꺼 둔 관객 DLL이 없습니다(CrowdDllOff\d3d9.dll).' 'No crowd DLL was turned off (CrowdDllOff\d3d9.dll).' }
    if($hasDll){ Fail '게임 폴더에 이미 d3d9.dll이 있어 되돌리지 않았습니다.' 'The game folder already has a d3d9.dll; nothing was moved back.' }
    $want=if(Test-Path -LiteralPath $shaFile){ ([IO.File]::ReadAllText($shaFile)).Trim() } else { '' }
    if($want -and (Sha $kept) -ne $want){ Fail '보관된 d3d9.dll의 해시가 꺼둘 때와 다릅니다. 되돌리지 않았습니다.' 'The kept d3d9.dll changed since it was turned off; it was not moved back.' }
    Move-Item -LiteralPath $kept -Destination $dll
    if($want -and (Sha $dll) -ne $want){ Fail '되돌린 d3d9.dll 확인 실패.' 'The restored d3d9.dll did not verify.' }
    if(Test-Path -LiteralPath $shaFile){ Remove-Item -LiteralPath $shaFile -Force }
    if(-not (Get-ChildItem -LiteralPath $dir -Force)){ Remove-Item -LiteralPath $dir -Force }
    $h=(Sha $dll).Substring(0,8)
    Say "관객 DLL 켜짐 (d3d9.dll $h)." "Crowd DLL on (d3d9.dll $h)."
    Done 0
} catch { Write-Host ('실패 / Failed: '+$_.Exception.Message); Done 1 }
