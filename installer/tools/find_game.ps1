# Rocksmith 2014 folder for the tools: the Steam paths in the registry and every Steam library in libraryfolders.vdf
# (as INSTALL.cmd finds it). Falls back to the Steam default folder, so the tools' own "not a game folder" message
# names it when nothing is found; -GameDir on any tool overrides this.
function Find-Game {
    $roots=@()
    foreach ($key in 'HKCU:\Software\Valve\Steam','HKLM:\SOFTWARE\WOW6432Node\Valve\Steam','HKLM:\SOFTWARE\Valve\Steam') {
        $v=Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
        if ($v.SteamPath) { $roots+=($v.SteamPath -replace '/','\') }
        if ($v.InstallPath) { $roots+=$v.InstallPath }
    }
    $libs=@('C:\Program Files (x86)\Steam')
    foreach ($root in ($roots | Select-Object -Unique)) {
        $libs+=$root
        $vdf=Join-Path $root 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            foreach ($m in [regex]::Matches((Get-Content -LiteralPath $vdf -Raw),'"path"\s+"([^"]+)"')) { $libs+=($m.Groups[1].Value -replace '\\\\','\') }
        }
    }
    foreach ($lib in ($libs | Select-Object -Unique)) {
        $dir=Join-Path $lib 'steamapps\common\Rocksmith2014'
        if (Test-Path -LiteralPath (Join-Path $dir 'Rocksmith2014.exe')) { return $dir }
    }
    return 'C:\Program Files (x86)\Steam\steamapps\common\Rocksmith2014'
}
