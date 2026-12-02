#Requires -Version 5.1
<#
.SYNOPSIS
Links the harness skills into each agent's user-level skills directory (Windows, macOS, Linux).

.DESCRIPTION
On Windows the links are directory junctions, which need neither admin rights nor Developer Mode.
With -WithAgents, the sub-agent files of agents/ are linked too, whatever -Stack says, and the common stack is always
included because every agent loads its skills. -Uninstall removes skill and sub-agent links alike. A file cannot be a junction,
so on Windows they are symbolic links, which need Developer Mode: without it the run stops before any link is created, with a message that says how to turn it on.
An existing skill with the same name is moved to ~/.moonlight-harness/backups/<timestamp>/<agent>/ before linking,
and -Uninstall moves the latest backup back. Sub-agent files are backed up under <agent>/agents/.

.EXAMPLE
./scripts/install.ps1 -DryRun
./scripts/install.ps1 -Agent claude,agents -Stack common,flutter
./scripts/install.ps1 -WithAgents
./scripts/install.ps1 -Uninstall
#>
[CmdletBinding()]
param(
  [string[]]$Agent = @('claude', 'agents'),
  [string[]]$Stack = @('all'),
  [switch]$WithAgents,
  [switch]$DryRun,
  [switch]$Uninstall,
  [switch]$List
)

$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$SkillsDir = Join-Path $Root 'skills'
$AgentsDir = Join-Path $Root 'agents'
$Conf = Join-Path $PSScriptRoot 'agents.conf'
$UserHome = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
$BackupRoot = if ($env:MOONLIGHT_HARNESS_BACKUP_DIR) { $env:MOONLIGHT_HARNESS_BACKUP_DIR } else { Join-Path (Join-Path $UserHome '.moonlight-harness') 'backups' }
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$IsWindowsHost = [System.Environment]::OSVersion.Platform -eq 'Win32NT'
$LinkType = if ($IsWindowsHost) { 'Junction' } else { 'SymbolicLink' }

function Invoke-Step([string]$Description, [scriptblock]$Action) {
  if ($DryRun) { Write-Host "    [dry-run] $Description" } else { & $Action | Out-Null }
}

function Split-List([string[]]$Value) {
  ($Value -join ',') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

function Get-AgentDir([string]$Name, [int]$Column = 1) {
  $entries = Get-Content $Conf | Where-Object { $_.Trim() -and $_ -notmatch '^\s*#' }
  $line = $entries | Where-Object { ($_.Trim() -split '\s+')[0] -eq $Name } | Select-Object -First 1
  if (-not $line) {
    $known = ($entries | ForEach-Object { ($_.Trim() -split '\s+')[0] }) -join ' '
    throw "Unknown agent '$Name'. Known: $known"
  }
  $parts = $line.Trim() -split '\s+'
  if ($parts.Count -le $Column) { return $null }
  [System.IO.Path]::GetFullPath($parts[$Column].Replace('$HOME', $UserHome))
}

function Get-SelectedStacks {
  $available = Get-ChildItem -LiteralPath $SkillsDir -Directory | Sort-Object Name | ForEach-Object { $_.Name }
  if ((Split-List $Stack) -contains 'all') { return $available }
  foreach ($name in Split-List $Stack) {
    if ($available -notcontains $name) { throw "Unknown stack '$name'. Known: $($available -join ' ')" }
    $name
  }
}

function Get-SelectedSkills {
  foreach ($name in Get-SelectedStacks) {
    Get-ChildItem -LiteralPath (Join-Path $SkillsDir $name) -Directory |
      Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
      Sort-Object Name
  }
}

function Get-SelectedAgentFiles {
  if (-not (Test-Path -LiteralPath $AgentsDir -PathType Container)) { return }
  Get-ChildItem -LiteralPath $AgentsDir -File -Filter '*.md' | Sort-Object Name
}

# The skills an agent file names in its "Load first" and "Load when the task needs it" bullets.
function Get-AgentSkillRefs([string]$Path) {
  $on = $false
  foreach ($line in Get-Content -LiteralPath $Path) {
    if ($line -match '^## ') {
      $on = ($line -eq '## Load first') -or ($line -eq '## Load when the task needs it')
      continue
    }
    if ($on -and $line.StartsWith('- `') -and $line -notmatch '\(third-party') {
      $head = ($line -split ': ', 2)[0]
      [regex]::Matches($head, '`([a-z0-9-]+)`') | ForEach-Object { $_.Groups[1].Value }
    }
  }
}

function Get-SkillStack([string]$Name) {
  $dir = Get-ChildItem -LiteralPath $SkillsDir -Directory |
    ForEach-Object { Join-Path $_.FullName $Name } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if ($dir) { Split-Path -Leaf (Split-Path -Parent $dir) }
}

function Show-MissingAgentSkills {
  $installed = @($skills | ForEach-Object { $_.Name })
  foreach ($file in Get-SelectedAgentFiles) {
    $stacksMissing = @(Get-AgentSkillRefs $file.FullName |
      Where-Object { $installed -notcontains $_ } |
      ForEach-Object { Get-SkillStack $_ } | Sort-Object -Unique)
    if ($stacksMissing.Count) {
      Write-Warning "$($file.Name) loads skills from stacks that are not selected: $($stacksMissing -join ' '). Add them with -Stack."
    }
  }
}

function Get-LinkTarget([string]$Path) {
  $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
  if ($item -and $item.LinkType) { return [string]($item.Target | Select-Object -First 1) }
  $null
}

function Test-PointsIntoRepo([string]$Path) {
  $target = Get-LinkTarget $Path
  if (-not $target) { return $false }
  foreach ($dir in $SkillsDir, $AgentsDir) {
    $prefix = $dir.TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
    if ($target.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  $false
}

function Remove-Link([string]$Path) {
  $isDirectory = (Get-Item -LiteralPath $Path -Force).PSIsContainer
  Invoke-Step "remove link $Path" {
    if ($isDirectory) { [System.IO.Directory]::Delete($Path, $false) } else { [System.IO.File]::Delete($Path) }
  }
}

# A file cannot be a junction, so agent files are symbolic links.
function New-RepoLink($Item, [string]$Target) {
  $type = if ($Item.PSIsContainer) { $LinkType } else { 'SymbolicLink' }
  Invoke-Step "$type $Target -> $($Item.FullName)" { New-Item -ItemType $type -Path $Target -Target $Item.FullName }
}

# On Windows, file symbolic links need Developer Mode (or an elevated shell). Probed before anything is moved.
function Test-CanLinkFiles([string]$Dest) {
  if ($DryRun -or -not $IsWindowsHost) { return $true }
  if (-not (Test-Path -LiteralPath $Dest)) { New-Item -ItemType Directory -Path $Dest -Force | Out-Null }
  $probe = Join-Path $Dest ".link-probe.$PID"
  try {
    New-Item -ItemType SymbolicLink -Path $probe -Target $PSCommandPath | Out-Null
    [System.IO.File]::Delete($probe)
    return $true
  } catch {
    # 0x80070522 is ERROR_PRIVILEGE_NOT_HELD; any other failure (disk, lock, permissions) must show its real error.
    $noPrivilege = $_.Exception -is [System.UnauthorizedAccessException] -or
      $_.Exception.HResult -eq -2147023582 -or $_.Exception.Message -match 'privilege'
    if ($noPrivilege) { return $false }
    throw
  }
}

function Install-Into([string]$AgentName, [string]$Dest, [object[]]$Items, [string]$BackupSub = '') {
  if (-not (Test-Path -LiteralPath $Dest)) {
    Invoke-Step "mkdir $Dest" { New-Item -ItemType Directory -Path $Dest -Force }
  }
  foreach ($skill in $Items) {
    $target = Join-Path $Dest $skill.Name
    $current = Get-LinkTarget $target
    if ($current -and $current.TrimEnd('\', '/') -eq $skill.FullName) {
      Write-Host "  = $($skill.Name)"
      continue
    }
    if ($current -or (Test-Path -LiteralPath $target)) {
      $backup = Join-Path (Join-Path $BackupRoot $Stamp) $AgentName
      if ($BackupSub) { $backup = Join-Path $backup $BackupSub }
      Write-Host "  ~ $($skill.Name) (backup of the existing one in $backup)"
      Invoke-Step "mkdir $backup" { New-Item -ItemType Directory -Path $backup -Force }
      Invoke-Step "move $target -> $backup" { Move-Item -LiteralPath $target -Destination $backup }
    } else {
      Write-Host "  + $($skill.Name)"
    }
    New-RepoLink $skill $target
  }
  if (Test-Path -LiteralPath $Dest) {
    foreach ($entry in Get-ChildItem -LiteralPath $Dest -Force) {
      if ((Test-PointsIntoRepo $entry.FullName) -and -not (Test-Path -LiteralPath (Get-LinkTarget $entry.FullName))) {
        Write-Host "  - $($entry.Name) (no longer in the harness)"
        Remove-Link $entry.FullName
      }
    }
  }
}

function Get-LatestBackup([string]$AgentName, [string]$SkillName, [string]$BackupSub = '') {
  if (-not (Test-Path -LiteralPath $BackupRoot)) { return $null }
  Get-ChildItem -LiteralPath $BackupRoot -Directory | Sort-Object Name -Descending |
    ForEach-Object {
      $folder = Join-Path $_.FullName $AgentName
      if ($BackupSub) { $folder = Join-Path $folder $BackupSub }
      Join-Path $folder $SkillName
    } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

function Uninstall-From([string]$AgentName, [string]$Dest, [string]$BackupSub = '') {
  if (-not (Test-Path -LiteralPath $Dest)) { return }
  foreach ($entry in Get-ChildItem -LiteralPath $Dest -Force) {
    if (Test-PointsIntoRepo $entry.FullName) {
      Write-Host "  - $($entry.Name)"
      Remove-Link $entry.FullName
      $backup = Get-LatestBackup $AgentName $entry.Name $BackupSub
      if ($backup) {
        Write-Host "  < $($entry.Name) (restored from $backup)"
        Invoke-Step "move $backup -> $Dest" { Move-Item -LiteralPath $backup -Destination (Join-Path $Dest $entry.Name) }
      }
    }
  }
}

if ($WithAgents -and -not ((Split-List $Stack) -contains 'all') -and -not ((Split-List $Stack) -contains 'common')) {
  $Stack = @('common') + @(Split-List $Stack)
}

$skills = @(Get-SelectedSkills)

if ($List) {
  $skills | ForEach-Object { "$($_.Parent.Name)/$($_.Name)" }
  if ($WithAgents) { Get-SelectedAgentFiles | ForEach-Object { "agents/$($_.Name)" } }
  exit 0
}

$duplicates = $skills | Group-Object Name | Where-Object { $_.Count -gt 1 } | ForEach-Object { $_.Name }
if ($duplicates) { throw "Skill names must be unique across stacks: $($duplicates -join ' ')" }

if ($WithAgents -and -not $Uninstall) {
  foreach ($name in Split-List $Agent) {
    $agentsDest = Get-AgentDir $name 2
    if ($agentsDest -and -not (Test-CanLinkFiles $agentsDest)) {
      throw 'Agent files need symbolic links. Turn on Developer Mode (Settings > System > For developers) and run again. No link was created.'
    }
  }
  Show-MissingAgentSkills
}

foreach ($name in Split-List $Agent) {
  $dest = Get-AgentDir $name
  Write-Host "$name -> $dest"
  if ($Uninstall) { Uninstall-From $name $dest } else { Install-Into $name $dest $skills }
  if ($WithAgents -or $Uninstall) {
    $agentsDest = Get-AgentDir $name 2
    if (-not $agentsDest) {
      if ($WithAgents) { Write-Host "$name agents: no agents directory in agents.conf, skipped" }
      continue
    }
    Write-Host "$name agents -> $agentsDest"
    if ($Uninstall) { Uninstall-From $name $agentsDest 'agents' } else { Install-Into $name $agentsDest @(Get-SelectedAgentFiles) 'agents' }
  }
}

if ($DryRun) { Write-Host 'Dry run: nothing changed.' }
