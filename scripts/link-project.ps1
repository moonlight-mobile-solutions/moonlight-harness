#Requires -Version 5.1
<#
.SYNOPSIS
Prepares a project for the harness: AGENTS.md, CLAUDE.md, .agents/, the .claude links and the .gitignore lines.
Never overwrites or deletes a file of the project. Content found in a real .claude/skills, .claude/rules or .claude/agents folder moves to .agents/.

.DESCRIPTION
.claude/skills, .claude/rules (and .claude/agents with -Agents) are relative symbolic links committed to the project. On Windows, creating them needs
Developer Mode (or an elevated shell), and the repo needs `git config core.symlinks true`.

.EXAMPLE
./scripts/link-project.ps1 -Project C:\dev\myapp -Name myapp -Stack flutter
./scripts/link-project.ps1 -Project C:\dev\myapp -Agents
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true, Position = 0)][string]$Project,
  [string]$Name,
  [string[]]$Stack = @('common'),
  [switch]$Agents,
  [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$Templates = Join-Path $Root 'harness/templates'
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false

if (-not (Test-Path -LiteralPath $Project -PathType Container)) { throw "Not a directory: $Project" }
$Project = (Resolve-Path -LiteralPath $Project).Path
if (-not $Name) { $Name = Split-Path -Leaf $Project }

$stacks = ($Stack -join ',') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
foreach ($s in $stacks) {
  if (-not (Test-Path -LiteralPath (Join-Path (Join-Path $Root 'skills') $s))) { throw "Unknown stack '$s'" }
}

$LinkDirs = @('skills', 'rules')
if ($Agents) { $LinkDirs += 'agents' }

function Invoke-Step([string]$Description, [scriptblock]$Action) {
  if ($DryRun) { Write-Host "    [dry-run] $Description" } else { & $Action | Out-Null }
}

function Test-Exists([string]$Path) {
  (Test-Path -LiteralPath $Path) -or (Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
}

function Skip([string]$Label) { Write-Host "  = $Label (already exists, left as is)" }

$agentsMd = Join-Path $Project 'AGENTS.md'
if (Test-Exists $agentsMd) { Skip 'AGENTS.md' } else {
  Write-Host '  + AGENTS.md'
  $text = [System.IO.File]::ReadAllText((Join-Path $Templates 'AGENTS.md'))
  $text = $text.Replace('{{PROJECT_NAME}}', $Name).Replace('{{STACKS}}', ($stacks -join ', '))
  Invoke-Step "write $agentsMd" { [System.IO.File]::WriteAllText($agentsMd, $text, $Utf8NoBom) }
}

$claudeMd = Join-Path $Project 'CLAUDE.md'
if (Test-Exists $claudeMd) { Skip 'CLAUDE.md' } else {
  Write-Host '  + CLAUDE.md'
  Invoke-Step "copy CLAUDE.md" { Copy-Item -LiteralPath (Join-Path $Templates 'CLAUDE.md') -Destination $claudeMd }
}

foreach ($dir in ($LinkDirs | ForEach-Object { ".agents/$_" })) {
  $path = Join-Path $Project $dir
  if (Test-Exists $path) { Skip "$dir/" } else {
    Write-Host "  + $dir/"
    Invoke-Step "mkdir $path" { New-Item -ItemType Directory -Path $path -Force }
  }
}

function Test-Link([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  [bool]($item -and $item.LinkType)
}

# Does not descend into links, so a loop cannot hang it.
function Find-Link([string]$Path) {
  foreach ($child in Get-ChildItem -LiteralPath $Path -Force) {
    if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { $child.FullName }
    elseif ($child.PSIsContainer) { Find-Link $child.FullName }
  }
}

function Test-CanSymlink {
  $name = ".link-probe.$PID"
  $probe = Join-Path (Join-Path $Project '.claude') $name
  $windows = [System.Environment]::OSVersion.Platform -eq 'Win32NT'
  if ($windows) { cmd /c "mklink /D `"$probe`" .link-probe-target >nul 2>&1" }
  else { sh -c 'ln -s .link-probe-target "$1" 2>/dev/null' sh $probe }
  $created = Test-Link $probe
  if ($created) {
    if ($windows) { cmd /c "rmdir `"$probe`"" } else { [System.IO.File]::Delete($probe) }
  }
  $global:LASTEXITCODE = 0
  $created
}

# Moves a real .claude/<dir> into .agents/<dir> so the link can take its place. All or nothing per folder,
# and only when nothing can be lost: no links involved and no name on both sides.
$migrated = @()
foreach ($dir in $LinkDirs) {
  $claudeRoot = Join-Path $Project '.claude'
  $agentsRoot = Join-Path $Project '.agents'
  $src = Join-Path $claudeRoot $dir
  $dst = Join-Path $agentsRoot $dir
  if (Test-Link $src) {
    $target = "$((Get-Item -LiteralPath $src -Force).Target)".Replace('\', '/')
    if ($target -ne "../.agents/$dir") { Write-Warning ".claude/$dir links to '$target', check that it is .agents/$dir" }
    continue
  }
  if (-not (Test-Path -LiteralPath $src)) { continue }
  if (-not (Test-Path -LiteralPath $src -PathType Container)) {
    Write-Warning ".claude/$dir is a file, not a link (cloned without core.symlinks?), so Claude Code does not read .agents/$dir"
    continue
  }
  if ((Test-Link $claudeRoot) -or (Test-Link $agentsRoot) -or (Test-Link $dst)) {
    Write-Warning ".claude/$dir not moved: .claude, .agents or .agents/$dir is a link. Sort it out by hand."
    continue
  }
  $links = @(Find-Link $src)
  if (Test-Path -LiteralPath $dst) { $links += @(Find-Link $dst) }
  if ($links.Count) {
    Write-Warning ".claude/$dir not moved, moving could break these links. Move the content by hand: $($links -join ', ')"
    continue
  }
  $repos = @(Get-ChildItem -LiteralPath $src -Recurse -Force -Filter '.git' | ForEach-Object FullName)
  if ($repos.Count) {
    Write-Warning ".claude/$dir not moved, it holds a Git repository or submodule. Move it with git mv: $($repos -join ', ')"
    continue
  }
  $entries = @(Get-ChildItem -LiteralPath $src -Force)
  $conflicts = @($entries | Where-Object { Test-Exists (Join-Path $dst $_.Name) } | ForEach-Object Name)
  if ($conflicts.Count) {
    Write-Warning ".claude/$dir not moved, these also exist in .agents/${dir}: $($conflicts -join ', '). Merge them by hand and run again."
    continue
  }
  if (-not $DryRun -and -not (Test-CanSymlink)) {
    Write-Warning ".claude/$dir not moved: cannot create symlinks here. On Windows, turn on Developer Mode (Settings > System > For developers) and run again."
    continue
  }
  foreach ($entry in $entries) {
    Write-Host "  > .claude/$dir/$($entry.Name) -> .agents/$dir/ (review before committing)"
    Invoke-Step "move $($entry.FullName)" { Move-Item -LiteralPath $entry.FullName -Destination (Join-Path $dst $entry.Name) }
  }
  Invoke-Step "remove $src" { Remove-Item -LiteralPath $src -Force }
  $migrated += $dir
}

foreach ($rule in Get-ChildItem -LiteralPath (Join-Path $Templates 'rules') -Filter '*.md') {
  $target = Join-Path (Join-Path $Project '.agents/rules') $rule.Name
  $claudeRules = Join-Path (Join-Path $Project '.claude') 'rules'
  if (Test-Exists $target) { Skip ".agents/rules/$($rule.Name)" }
  elseif (-not (Test-Link $claudeRules) -and (Test-Path -LiteralPath (Join-Path $claudeRules $rule.Name))) { Skip ".claude/rules/$($rule.Name)" }
  else {
    Write-Host "  + .agents/rules/$($rule.Name)"
    Invoke-Step "copy $($rule.Name)" { Copy-Item -LiteralPath $rule.FullName -Destination $target }
  }
}

$claudeDir = Join-Path $Project '.claude'
foreach ($dir in $LinkDirs) {
  $link = Join-Path $claudeDir $dir
  if ((Test-Exists $link) -and -not ($DryRun -and $migrated -contains $dir)) { Skip ".claude/$dir"; continue }
  Write-Host "  + .claude/$dir -> ../.agents/$dir"
  Invoke-Step "mkdir $claudeDir" { New-Item -ItemType Directory -Path $claudeDir -Force }
  Invoke-Step "symlink $link -> ../.agents/$dir" {
    Push-Location $claudeDir
    try {
      if ([System.Environment]::OSVersion.Platform -eq 'Win32NT') {
        cmd /c mklink /D $dir "..\.agents\$dir" | Out-Null
      } else {
        ln -s "../.agents/$dir" $dir
      }
    } finally {
      Pop-Location
    }
  }
  if (-not $DryRun -and -not (Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue)) {
    Write-Warning "Could not create .claude/$dir. On Windows, turn on Developer Mode (Settings > System > For developers) and run again."
  }
}

$gitignore = Join-Path $Project '.gitignore'

function Test-Line([string]$Line) {
  if (-not (Test-Path -LiteralPath $gitignore)) { return $false }
  ([System.IO.File]::ReadAllText($gitignore) -split "`r?`n") -ccontains $Line
}

function Add-Line([string]$Line) {
  Write-Host "  + .gitignore: $Line"
  $prefix = ''
  if ((Test-Path -LiteralPath $gitignore) -and ([System.IO.File]::ReadAllText($gitignore) -notmatch '(^|\n)\z')) { $prefix = "`n" }
  Invoke-Step "append $Line" { [System.IO.File]::AppendAllText($gitignore, "$prefix$Line`n", $Utf8NoBom) }
}

# Ignore patterns go first, so every exception the project already has still wins over them.
function Add-LineOnTop([string]$Line) {
  Write-Host "  + .gitignore: $Line"
  Invoke-Step "prepend $Line" {
    [byte[]]$old = @()
    if (Test-Path -LiteralPath $gitignore) { $old = [System.IO.File]::ReadAllBytes($gitignore) }
    $skip = 0
    if ($old.Length -ge 3 -and $old[0] -eq 0xEF -and $old[1] -eq 0xBB -and $old[2] -eq 0xBF) { $skip = 3 }
    [byte[]]$head = $Utf8NoBom.GetBytes("$Line`n")
    $stream = New-Object System.IO.MemoryStream
    $stream.Write($head, 0, $head.Length)
    $stream.Write($old, $skip, $old.Length - $skip)
    [System.IO.File]::WriteAllBytes($gitignore, $stream.ToArray())
  }
}

# A global gitignore may hide the agent files, so the project re-includes them.
foreach ($line in '!AGENTS.md', '!CLAUDE.md', '!.agents/') {
  if (-not (Test-Line $line)) { Add-Line $line }
}

foreach ($line in 'CLAUDE.local.md', '.claude/settings.local.json', '.env') {
  if (-not (Test-Line $line)) { Add-LineOnTop $line }
}

if (-not (Test-Line '.env.*')) {
  Add-LineOnTop '.env.*'
  if (-not (Test-Line '!.env.example')) { Add-Line '!.env.example' }
}

function Test-Ignored([string]$Path) {
  git -C $Project check-ignore -q --no-index $Path 2>$null
  $LASTEXITCODE -eq 0
}

# A real folder may hold personal files, so only a link (or one a dry run would create) is ever re-included.
function Test-Linked([string]$Dir) {
  $link = Join-Path (Join-Path $Project '.claude') $Dir
  if (Test-Link $link) {
    $target = "$((Get-Item -LiteralPath $link -Force).Target)".Replace('\', '/').TrimEnd('/')
    return $target -match "(^|/)\.agents/$Dir$"
  }
  $DryRun -and (-not (Test-Exists $link) -or $migrated -contains $Dir)
}

# When the whole .claude/ is ignored, only the links are re-included; everything else in it stays ignored.
function Add-LinkException {
  $dirs = @($LinkDirs)
  if (-not $Agents -and (Test-Link (Join-Path (Join-Path $Project '.claude') 'agents'))) { $dirs += 'agents' }
  $hidden = @($dirs | Where-Object { (Test-Linked $_) -and (Test-Ignored ".claude/$_") })
  if (-not $hidden.Count) { return }
  if (-not (Test-Ignored '.claude/link-project-probe')) {
    Write-Warning "Ignored by name in .gitignore, so these links will not be committed: $($hidden -join ', ')"
    return
  }
  $origin = "$(git -C $Project check-ignore -v --no-index .claude/link-project-probe 2>$null)"
  if ($origin -match '\.claude/\.gitignore:') {
    Write-Warning ".claude/.gitignore hides the links: $($hidden -join ', '). Re-include them there by hand."
    return
  }
  if (-not (Test-Line '.claude/*')) { Add-LineOnTop '.claude/*' }
  Add-Line '!.claude/'
  foreach ($dir in $hidden) {
    Add-Line "!.claude/$dir"
    if (-not $DryRun -and (Test-Ignored ".claude/$dir")) { Write-Warning ".claude/$dir is still ignored." }
  }
}

$ErrorActionPreference = 'Continue'
git -C $Project rev-parse --git-dir 2>$null | Out-Null
if ($LASTEXITCODE -eq 0) {
  Add-LinkException
  if (-not $DryRun -and -not (Test-Ignored '.env')) { Write-Warning '.env is not ignored: a rule in .gitignore re-includes it.' }
} else {
  Write-Warning 'Not a Git repository yet: after git init, run again so the ignore rules can be checked.'
}
$global:LASTEXITCODE = 0
$ErrorActionPreference = 'Stop'

if ($Agents -and -not $DryRun) {
  $agentsPath = Join-Path $Project '.agents/agents'
  if (-not (Test-Path -LiteralPath $agentsPath) -or -not @(Get-ChildItem -LiteralPath $agentsPath -Force).Count) {
    Write-Warning '.agents/agents is empty and Git does not track empty folders: add an agent and commit it together with the .claude/agents link.'
  }
}

if ($DryRun) { Write-Host 'Dry run: nothing changed.' } else { Write-Host 'Done. Fill the TODO markers in AGENTS.md.' }
