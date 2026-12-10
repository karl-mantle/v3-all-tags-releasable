<#
Validates common/country_creation/00_releasable_countries.txt against the installed Victoria 3.
Usage:  powershell -ExecutionPolicy Bypass -File validate.ps1 [-GamePath <...\Victoria 3>] [-ModRoot <mod folder>]
Exit code 0 = no problems, 1 = problems found.
Keep this file ASCII-only (Windows PowerShell 5.1 reads BOM-less files as ANSI).
#>
param(
    [string]$GamePath,
    [string]$ModRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path,
    # Game tags intentionally left out of the mod
    [string[]]$Excluded = @('EDE')
)
$ErrorActionPreference = 'Stop'

# ---------- locate game ----------
if (-not $GamePath) {
    $libs = @()
    foreach ($steam in @("${env:ProgramFiles(x86)}\Steam", "$env:ProgramFiles\Steam")) {
        $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
        if (Test-Path $vdf) {
            $libs += [regex]::Matches([IO.File]::ReadAllText($vdf), '"path"\s+"([^"]+)"') | ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
        }
    }
    foreach ($l in $libs) { $p = Join-Path $l 'steamapps\common\Victoria 3'; if (Test-Path $p) { $GamePath = $p; break } }
    if (-not $GamePath) { throw 'Victoria 3 install not found; pass -GamePath' }
}
$Game = Join-Path $GamePath 'game'
$ModFile = Join-Path $ModRoot 'common\country_creation\00_releasable_countries.txt'

# ---------- helpers ----------
function Read-PdxFile($p) { ([IO.File]::ReadAllText($p)) -replace '#[^\n]*', '' }
function Get-TopBlocks([string]$t) {
    $res = New-Object System.Collections.Generic.List[object]
    $rx = [regex]'\G\s*([A-Za-z0-9_\-\.:]+)\s*=\s*\{'
    $skip = [regex]'\G\s*\S+'
    $i = 0; $n = $t.Length
    while ($i -lt $n) {
        $m = $rx.Match($t, $i)
        if (-not $m.Success) { $m2 = $skip.Match($t, $i); if (-not $m2.Success) { break }; $i = $m2.Index + $m2.Length; continue }
        $d = 1; $j = $m.Index + $m.Length
        while ($j -lt $n -and $d -gt 0) { $c = $t[$j]; if ($c -eq '{') { $d++ } elseif ($c -eq '}') { $d-- }; $j++ }
        $start = $m.Index + $m.Length
        $res.Add([pscustomobject]@{ Key = $m.Groups[1].Value; Body = $t.Substring($start, $j - 1 - $start) })
        $i = $j
    }
    $res
}
function Get-SubList($body, $key) {
    $m = [regex]::Match($body, "(?<![A-Za-z_])$key\s*=\s*\{([^{}]*)\}")
    if (-not $m.Success) { return $null }
    @($m.Groups[1].Value -split '\s+' | Where-Object { $_ } | ForEach-Object { $_.Trim('"') })
}
$problems = 0
function Write-Section($title, $items, [switch]$IsProblem) {
    $items = @($items | Where-Object { $_ })
    "`n== $title ($($items.Count)) =="
    if ($items.Count -eq 0) { '  none' } else { $items | ForEach-Object { "  $_" } }
    if ($IsProblem -and $items.Count) { $script:problems += $items.Count }
}

# ---------- game data ----------
$stateProv = @{}; $provState = @{}
foreach ($f in Get-ChildItem "$Game\map_data\state_regions\*.txt") {
    foreach ($b in Get-TopBlocks (Read-PdxFile $f.FullName)) {
        if ($b.Key -notlike 'STATE_*') { continue }
        $pl = @(Get-SubList $b.Body 'provinces')
        $stateProv[$b.Key] = $pl
        foreach ($p in $pl) { $provState[$p.ToUpper()] = $b.Key }
    }
}
$tags = @{}
foreach ($f in Get-ChildItem "$Game\common\country_definitions\*.txt") {
    foreach ($b in Get-TopBlocks (Read-PdxFile $f.FullName)) {
        $tags[$b.Key] = [pscustomobject]@{
            File     = $f.Name
            Dynamic  = ($b.Body -match 'dynamic_country_definition\s*=\s*yes')
            Cultures = @(Get-SubList $b.Body 'cultures')
            Capital  = [regex]::Match($b.Body, 'capital\s*=\s*(\w+)').Groups[1].Value
            Type     = [regex]::Match($b.Body, 'country_type\s*=\s*(\w+)').Groups[1].Value
        }
    }
}
$cultures = @{}
foreach ($f in Get-ChildItem "$Game\common\cultures\*.txt") { foreach ($b in Get-TopBlocks (Read-PdxFile $f.FullName)) { $cultures[$b.Key] = 1 } }
$homelands = @{}
foreach ($f in Get-ChildItem "$Game\common\history\states\*.txt") {
    foreach ($m in [regex]::Matches((Read-PdxFile $f.FullName), 'add_homeland\s*=\s*cu:(\w+)')) { $homelands[$m.Groups[1].Value] = 1 + [int]$homelands[$m.Groups[1].Value] }
}
$formables = @{}
foreach ($f in Get-ChildItem "$Game\common\country_formation\*.txt") { foreach ($b in Get-TopBlocks (Read-PdxFile $f.FullName)) { $formables[$b.Key] = 1 } }
$startTags = @{}
foreach ($f in Get-ChildItem "$Game\common\history\states\*.txt") {
    foreach ($m in [regex]::Matches((Read-PdxFile $f.FullName), 'country\s*=\s*c:(\w+)')) { $startTags[$m.Groups[1].Value] = 1 }
}
$vanillaBlocks = Get-TopBlocks (Read-PdxFile "$Game\common\country_creation\00_releasable_countries.txt")
$vanilla = @{}; foreach ($b in $vanillaBlocks) { $vanilla[$b.Key] = $b.Body }

# ---------- versions ----------
$gameVer = '?'
$ls = Join-Path $GamePath 'launcher\launcher-settings.json'
if (Test-Path $ls) { $gameVer = [regex]::Match([IO.File]::ReadAllText($ls), '"rawVersion"\s*:\s*"([^"]+)"').Groups[1].Value }
$modVer = '?'
$meta = Join-Path $ModRoot '.metadata\metadata.json'
if (Test-Path $meta) { $modVer = [regex]::Match([IO.File]::ReadAllText($meta), '"supported_game_version"\s*:\s*"([^"]+)"').Groups[1].Value }

# ---------- mod data ----------
$modRaw = [IO.File]::ReadAllText($ModFile)
$modEntries = Get-TopBlocks ($modRaw -replace '#[^\n]*', '')
$modCount = @{}; foreach ($e in $modEntries) { $modCount[$e.Key] = 1 + [int]$modCount[$e.Key] }

"Game: $GamePath (version $gameVer)"
"Mod metadata supported_game_version: $modVer"
"Game: $($stateProv.Count) states, $($provState.Count) provinces, $($tags.Count) tags, $($cultures.Count) cultures"
"Mod:  $($modEntries.Count) entries"
$verOk = $false
if ($gameVer -ne '?' -and $modVer -ne '?') {
    $verOk = $gameVer -like ($modVer -replace '\*', '*')
}
if (-not $verOk) { "`n!! metadata supported_game_version ($modVer) does not match game $gameVer"; $problems++ }

# ---------- tag checks ----------
Write-Section 'Duplicate tags in mod' ($modCount.GetEnumerator() | Where-Object { $_.Value -gt 1 } | ForEach-Object { $_.Key }) -IsProblem
Write-Section 'Mod tags that no longer exist in the game (REMOVE)' ($modCount.Keys | Where-Object { -not $tags.ContainsKey($_) } | Sort-Object) -IsProblem

$missing = foreach ($t in ($tags.Keys | Sort-Object)) {
    if ($modCount.ContainsKey($t) -or $tags[$t].Dynamic -or $Excluded -contains $t) { continue }
    $src = if ($vanilla.ContainsKey($t)) { 'vanilla-releasable' } elseif ($formables.ContainsKey($t)) { 'formable' } elseif ($startTags.ContainsKey($t)) { 'start-history' } else { 'no-land-defined' }
    "{0}  type={1}  source={2}  capital={3}  cultures={4}  [{5}]" -f $t, $tags[$t].Type, $src, $tags[$t].Capital, ($tags[$t].Cultures -join ' '), $tags[$t].File
}
Write-Section 'Game tags with no entry in mod (ADD)' $missing -IsProblem
Write-Section 'Excluded on purpose (info)' ($Excluded | Where-Object { $tags.ContainsKey($_) })
Write-Section 'Excluded tags that no longer exist (update the exclude list)' ($Excluded | Where-Object { -not $tags.ContainsKey($_) }) -IsProblem

# ---------- entry checks ----------
$badKeys = @(); $badAi = @(); $badS = @(); $badP = @(); $dupP = @(); $empty = @(); $cultureIssues = @(); $dupS = @()
$allowed = @('states', 'provinces', 'use_culture_states', 'ai_will_do')
foreach ($e in $modEntries) {
    foreach ($km in [regex]::Matches($e.Body, '(?m)^\s*([A-Za-z_]+)\s*=')) {
        if ($allowed -cnotcontains $km.Groups[1].Value) { $badKeys += "$($e.Key): $($km.Groups[1].Value)" }
    }
    if ($e.Body -notmatch 'ai_will_do\s*=\s*\{\s*always\s*=\s*no\s*\}') { $badAi += $e.Key }
    $sts = Get-SubList $e.Body 'states'; $prs = Get-SubList $e.Body 'provinces'
    $usesCulture = $e.Body -cmatch 'use_culture_states\s*=\s*yes'
    if (-not $sts -and -not $prs -and -not $usesCulture) { $empty += $e.Key }
    $seenS = @{}
    foreach ($s in $sts) {
        if (-not $stateProv.ContainsKey($s)) { $badS += "$($e.Key): $s" }
        if ($seenS.ContainsKey($s)) { $dupS += "$($e.Key): $s" }; $seenS[$s] = 1
    }
    $seen = @{}
    foreach ($p in $prs) {
        $P = $p.ToUpper()
        if ($seen.ContainsKey($P)) { $dupP += "$($e.Key): $p" }; $seen[$P] = 1
        if ($P -notmatch '^X[0-9A-F]{6}$') { $badP += "$($e.Key): $p (malformed)" }
        elseif (-not $provState.ContainsKey($P)) { $badP += "$($e.Key): $p" }
    }
    if ($usesCulture -and $tags.ContainsKey($e.Key)) {
        $cs = $tags[$e.Key].Cultures
        if (-not $cs) { $cultureIssues += "$($e.Key): tag has no cultures defined" }
        $withHome = @($cs | Where-Object { $homelands.ContainsKey($_) })
        foreach ($c in $cs) { if (-not $cultures.ContainsKey($c)) { $cultureIssues += "$($e.Key): culture '$c' does not exist" } }
        if ($cs -and $withHome.Count -eq 0) { $cultureIssues += "$($e.Key): none of its cultures ($($cs -join ' ')) has a homeland -> releases with no land" }
    }
}
Write-Section 'Restrictions / unexpected keys (only states, provinces, use_culture_states, ai_will_do allowed; case-sensitive)' $badKeys -IsProblem
Write-Section 'ai_will_do not "{ always = no }"' $badAi -IsProblem
Write-Section 'Entries with no land' $empty -IsProblem
Write-Section 'Invalid STATE references' $badS -IsProblem
Write-Section 'Invalid province references' $badP -IsProblem
Write-Section 'use_culture_states problems' $cultureIssues -IsProblem
Write-Section 'Duplicate states within an entry' $dupS -IsProblem
Write-Section 'Duplicate provinces within an entry' $dupP -IsProblem

# header comments
$hdr = @()
$lines = $modRaw -split "`n"
for ($k = 0; $k -lt $lines.Count; $k++) {
    if ($lines[$k] -match '^([A-Z0-9]{3}) = \{') {
        $t = $matches[1]
        if ($k -lt 2 -or $lines[$k - 2] -notmatch "^# $t ") { $hdr += "line $($k + 1): $t" }
    }
}
Write-Section 'Entries missing their "# TAG Name" header (cosmetic)' $hdr

"`nTOTAL PROBLEMS: $problems"
if ($problems) { exit 1 } else { exit 0 }
