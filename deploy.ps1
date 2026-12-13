<#
.SYNOPSIS
    Builds a clean, uploadable copy ("deployment") of a Victoria 3 mod repo.

.DESCRIPTION
    Run from inside the mod's repo folder (e.g. mod\v3-realistic-starting-literacy),
    or double-click deploy.cmd next to this script.

    - Reads .metadata\metadata.deploy.json for the release title and metadata.
    - Creates/refreshes a sibling folder  mod\<Title>  (e.g. mod\Realistic Starting Literacy).
    - Copies only Victoria 3 game folders (allowlist below), thumbnail.png, and .metadata.
    - In the copy, .metadata\metadata.json is replaced by metadata.deploy.json.
    - Never copies .git, .vscode, .claude, assets, _tools, scripts, READMEs, caches, etc.

    The repo stays the "staging" mod (its metadata.json title is the repo slug);
    the deployed folder is what you upload to Steam Workshop / Paradox Mods.
#>
[CmdletBinding()]
param(
    # Show what would be copied without writing anything.
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# --- Settings ----------------------------------------------------------------

# Top-level folders the game reads from a mod. Anything else is left out.
$GameFolders = @(
    'common', 'events', 'gfx', 'gui', 'localization', 'map_data',
    'music', 'sound', 'fonts', 'data_binding', 'content_source'
)

# Top-level files to include if present (Workshop preview image).
$RootFiles = @('thumbnail.png')

# Names / patterns never copied, at any depth inside the allowed folders.
$ExcludeNames = @(
    '.git', '.gitignore', '.gitattributes', '.gitkeep', '.vscode', '.claude', '.idea',
    '__pycache__', '.venv', 'node_modules', 'Thumbs.db', 'desktop.ini', '.DS_Store'
)
$ExcludePatterns = @('*.py', '*.pyc', '*.md', '*.bak', '*.tmp', '*.orig', '*~', '*.code-workspace')

# --- Helpers -----------------------------------------------------------------

function Write-Step($msg) { Write-Host "  $msg" }
function Stop-Deploy($msg) { Write-Host ""; Write-Host "DEPLOY FAILED: $msg" -ForegroundColor Red; exit 1 }

function Test-Excluded([string]$name) {
    if ($ExcludeNames -contains $name) { return $true }
    foreach ($p in $ExcludePatterns) { if ($name -like $p) { return $true } }
    return $false
}

function Write-Utf8NoBom([string]$path, [string]$text) {
    [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-SafeFolderName([string]$name) {
    $invalid = [System.IO.Path]::GetInvalidFileNameChars() -join ''
    $clean = ($name -replace "[$([regex]::Escape($invalid))]", '').Trim().TrimEnd('.')
    return $clean
}

# --- Locate the mod repo -----------------------------------------------------

# Prefer the current folder; fall back to the folder this script lives in.
$Source = (Get-Location).ProviderPath
if (-not (Test-Path (Join-Path $Source '.metadata\metadata.json'))) {
    $Source = $PSScriptRoot
}
if (-not (Test-Path (Join-Path $Source '.metadata\metadata.json'))) {
    Stop-Deploy "No .metadata\metadata.json here. Run this from inside a mod folder."
}
$Source = (Resolve-Path $Source).ProviderPath.TrimEnd('\')
$ModsDir = Split-Path $Source -Parent
$RepoName = Split-Path $Source -Leaf

$DeployJsonPath = Join-Path $Source '.metadata\metadata.deploy.json'
if (-not (Test-Path $DeployJsonPath)) {
    Stop-Deploy ".metadata\metadata.deploy.json not found in $RepoName. Create it (copy metadata.json and set the release title)."
}

$DeployJsonText = [System.IO.File]::ReadAllText($DeployJsonPath)
try { $DeployMeta = $DeployJsonText | ConvertFrom-Json }
catch { Stop-Deploy "metadata.deploy.json is not valid JSON: $($_.Exception.Message)" }

if ([string]::IsNullOrWhiteSpace($DeployMeta.name)) { Stop-Deploy "metadata.deploy.json has no ""name""." }

$Title = $DeployMeta.name
$FolderName = Get-SafeFolderName $Title
if (-not $FolderName) { Stop-Deploy "Title '$Title' gives an empty folder name." }
$Target = Join-Path $ModsDir $FolderName

if ($Target.TrimEnd('\') -ieq $Source) {
    Stop-Deploy "Deploy folder would be the repo itself. Give metadata.deploy.json a title different from the repo name."
}

# Staging convention check: repo metadata.json should be titled with the repo name.
try {
    $RepoMeta = [System.IO.File]::ReadAllText((Join-Path $Source '.metadata\metadata.json')) | ConvertFrom-Json
    if ($RepoMeta.name -ne $RepoName) {
        Write-Host "  Note: repo metadata.json title is '$($RepoMeta.name)', expected '$RepoName' (staging title)." -ForegroundColor Yellow
    }
} catch {
    Write-Host "  Note: couldn't read repo metadata.json: $($_.Exception.Message)" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "Deploying $RepoName  ->  $FolderName" -ForegroundColor Cyan
Write-Step "from: $Source"
Write-Step "to:   $Target"
if ($DryRun) { Write-Step "(dry run: nothing will be written)" }

# --- Build the file list -----------------------------------------------------

$files = New-Object System.Collections.Generic.List[string]   # relative paths

function Add-Tree([string]$dir, [string]$rel) {
    foreach ($item in Get-ChildItem -LiteralPath $dir -Force) {
        if (Test-Excluded $item.Name) { continue }
        $childRel = if ($rel) { "$rel\$($item.Name)" } else { $item.Name }
        if ($item.PSIsContainer) { Add-Tree $item.FullName $childRel }
        else { $files.Add($childRel) }
    }
}

$included = @()
$skipped = @()
foreach ($item in Get-ChildItem -LiteralPath $Source -Force) {
    if ($item.PSIsContainer -and ($GameFolders -contains $item.Name)) {
        Add-Tree $item.FullName $item.Name
        $included += "$($item.Name)\"
    }
    elseif (-not $item.PSIsContainer -and ($RootFiles -contains $item.Name)) {
        $files.Add($item.Name)
        $included += $item.Name
    }
    elseif ($item.Name -ne '.metadata') {
        $skipped += $(if ($item.PSIsContainer) { "$($item.Name)\" } else { $item.Name })
    }
}

if ($files.Count -eq 0) { Stop-Deploy "No game files found (looked for: $($GameFolders -join ', '))." }

Write-Step "including: $($included -join ', '), .metadata\ ($($files.Count) files)"
Write-Step "leaving out: $($skipped -join ', ')"

# --- Carry over things the uploader writes into the deployed folder ----------

$carriedId = $null
$carriedThumb = $null
if (Test-Path $Target) {
    $oldMetaPath = Join-Path $Target '.metadata\metadata.json'
    if (Test-Path $oldMetaPath) {
        try {
            $old = [System.IO.File]::ReadAllText($oldMetaPath) | ConvertFrom-Json
            if ($old.id -and -not $DeployMeta.id) { $carriedId = [string]$old.id }
        } catch { }
    }
    $oldThumb = Join-Path $Target 'thumbnail.png'
    if ((Test-Path $oldThumb) -and -not ($files -contains 'thumbnail.png')) {
        $carriedThumb = [System.IO.File]::ReadAllBytes($oldThumb)
    }
}

if ($DryRun) {
    $files | Sort-Object | ForEach-Object { Write-Host "    $_" }
    Write-Host ""; Write-Host "Dry run done." -ForegroundColor Green
    exit 0
}

# --- Clear the old deployment (safely) ---------------------------------------

if (Test-Path $Target) {
    if (Test-Path (Join-Path $Target '.git')) {
        Stop-Deploy "'$Target' is a git repo. Refusing to overwrite it."
    }
    if (-not (Test-Path (Join-Path $Target '.metadata\metadata.json'))) {
        Stop-Deploy "'$Target' exists but isn't a mod folder. Refusing to overwrite it; move it away first."
    }
    Remove-Item -LiteralPath $Target -Recurse -Force
}

# --- Copy ---------------------------------------------------------------------

New-Item -ItemType Directory -Path $Target | Out-Null
foreach ($rel in $files) {
    $dest = Join-Path $Target $rel
    $destDir = Split-Path $dest -Parent
    if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
    Copy-Item -LiteralPath (Join-Path $Source $rel) -Destination $dest -Force
}

# .metadata: only metadata.json, taken from metadata.deploy.json
$metaDir = Join-Path $Target '.metadata'
New-Item -ItemType Directory -Path $metaDir -Force | Out-Null
$metaText = $DeployJsonText.TrimStart([char]0xFEFF)
if ($carriedId) {
    $metaText = [regex]::Replace($metaText, '"id"\s*:\s*""', ('"id": "' + $carriedId + '"'), 1)
}
Write-Utf8NoBom (Join-Path $metaDir 'metadata.json') $metaText

if ($carriedThumb) {
    [System.IO.File]::WriteAllBytes((Join-Path $Target 'thumbnail.png'), $carriedThumb)
}

# --- Report ------------------------------------------------------------------

Write-Host ""
Write-Host "Deployed '$Title' ($($files.Count) files) to:" -ForegroundColor Green
Write-Host "  $Target"
if ($carriedId) {
    Write-Host "  Kept Workshop id $carriedId from the previous deployment. Put it in metadata.deploy.json so it's permanent." -ForegroundColor Yellow
}
if ($carriedThumb) {
    Write-Host "  Kept thumbnail.png from the previous deployment. Put it in the repo root so it's permanent." -ForegroundColor Yellow
}
if (-not ($files -contains 'thumbnail.png') -and -not $carriedThumb) {
    Write-Host "  No thumbnail.png in the repo root: the Workshop upload will need one." -ForegroundColor Yellow
}
