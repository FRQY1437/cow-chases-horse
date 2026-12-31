<#
Bounded retention for build_package.ps1; Windows PowerShell 5.1 / PowerShell 7.
Default is a read-only plan. -Apply deletes only recognized, flat build folders
inside PackageRoot (which must be named _package). No desktop cleanup.
Keep two root backups, two releases, and two previous releases by default.
Protected folders count toward those limits; unsafe/unknown folders never do.
Candidates/root/publish stages require an inactive owner PID and age over StaleHours.
Any child directory, reparse point, source/config/save or unknown file is kept.
For ANY stale inactive candidate or local publish stage, trim ONLY its top-level
known EXE/PCK; logs/data/other files and the directory remain. Linked stages are skipped.
-Json emits one JSON array on stdout; cleanup warnings go to stderr.
A successful publisher passes its existing exclusive lock; standalone -Apply
acquires the same lock without waiting. Retention never stops any process.
#>
[CmdletBinding()]
param(
    [string]$PackageRoot = '',
    [string[]]$ProtectPath = @(),
    [switch]$Apply,
    [System.IO.FileStream]$PublishLock = $null,
    [ValidateRange(1, 10)][int]$KeepBackups = 2,
    [ValidateRange(1, 10)][int]$KeepReleases = 2,
    [ValidateRange(1, 10)][int]$KeepPrevious = 2,
    [ValidateRange(24, 8760)][int]$StaleHours = 24,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
# In Windows PowerShell 5.1, $PSScriptRoot can be empty while parameter defaults
# are evaluated by -File. Resolve the default only after entering script scope.
if ($PackageRoot -eq '') { $PackageRoot = Join-Path (Split-Path -Parent $PSScriptRoot) '_package' }

function Get-FullRetentionPath([string]$Path) {
    return [System.IO.Path]::GetFullPath($Path).TrimEnd([char[]]'\/')
}
function Test-RetentionAncestry([string]$Path) {
    $cursor = Get-Item -LiteralPath $Path -Force
    while ($null -ne $cursor) {
        if (($cursor.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
        $cursor = $cursor.Parent
    }
    return $true
}
function Get-RetentionTagTime([string]$Tag) {
    if ($Tag -notmatch '^b(\d{8}_\d{6})_(\d+)$') { return $null }
    $time = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Matches[1], 'yyyyMMdd_HHmmss',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeLocal, [ref]$time)) { return $null }
    return $time.ToUniversalTime()
}
function Get-LegacyReleaseTime([string]$Name) {
    if ($Name -notmatch '^cow_chase_horse_(\d{8}_\d{4})$') { return $null }
    $time = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Matches[1], 'yyyyMMdd_HHmm',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeLocal, [ref]$time)) { return $null }
    return $time.ToUniversalTime()
}
function Test-RetentionExe([string]$Directory) {
    $path = Join-Path $Directory 'cow_chase_horse_godot.exe'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    $file = Get-Item -LiteralPath $path -Force
    return ($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0
}
function Get-ManagedReleaseTime([string]$Directory) {
    $path = Join-Path $Directory '.build-artifact.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    $file = Get-Item -LiteralPath $path -Force
    if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or $file.Length -gt 16384) { return $null }
    try {
        $marker = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($marker.schemaVersion -ne 1 -or $marker.managedBy -ne 'cow_chase_horse.build_package' -or
                $marker.kind -ne 'release' -or $null -eq (Get-RetentionTagTime ([string]$marker.tag))) { return $null }
        $time = [datetime]::MinValue
        if (-not [datetime]::TryParseExact([string]$marker.publishedUtc, 'o',
                [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::RoundtripKind, [ref]$time)) { return $null }
        if ($time.Kind -ne [DateTimeKind]::Utc) { return $null }
        return $time
    } catch { return $null }
}
function Get-RetentionResult([string]$Kind, [string]$Path, [string]$Action, [string]$Reason) {
    return [pscustomobject]@{ Kind = $Kind; Path = $Path; Action = $Action; Reason = $Reason }
}
function Test-RetentionProtected([string]$Path) {
    foreach ($protected in $script:RetentionProtected) {
        if ($Path.Equals($protected, [StringComparison]::OrdinalIgnoreCase) -or
                $Path.StartsWith($protected + '\', [StringComparison]::OrdinalIgnoreCase) -or
                $protected.StartsWith($Path + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}
function Get-RetentionUnsafeReason([string]$Path, [string]$Kind) {
    if (-not (Test-RetentionAncestry $Path)) { return 'reparse point in directory ancestry' }
    $normalFiles = @('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck', 'windows_xinput_bridge.dll')
    if ($Kind -eq 'Release' -or $Kind -eq 'Previous') {
        $normalFiles += @('tts_bridge.ps1', '使用说明.txt', '.build-artifact.json')
    }
    foreach ($child in @(Get-ChildItem -LiteralPath $Path -Force)) {
        if (($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return 'reparse point in artifact folder' }
        # All package/staging folders produced by this packager are flat. Never
        # recurse into an unknown directory, including source or save folders.
        if ($child.PSIsContainer) { return 'contains an unknown child directory' }
        if ($child.Extension -match '^\.(cfg|ini|sav|save|db|sqlite|gd|gdshader|tscn|tres|godot|py|cs|csproj|sln|c|cpp|h|hpp|bat|cmd|zip|7z|rar)$') {
            return 'contains source, configuration, save, or archive data'
        }
        if ($normalFiles -notcontains $child.Name) { return 'contains an unknown artifact file' }
    }
    return ''
}
function Test-RetentionOwnerInactive([string]$OwnerText) {
    $ownerId = 0
    if (-not [int]::TryParse($OwnerText, [ref]$ownerId) -or $ownerId -le 0) { return $false }
    try {
        $null = Get-Process -Id $ownerId -ErrorAction Stop
        return $false
    } catch {
        # Failure to inspect a process is NOT permission to remove its files.
        return $_.CategoryInfo.Category -eq [System.Management.Automation.ErrorCategory]::ObjectNotFound
    }
}
function Get-CandidateTrimUnsafeReason([string]$Path) {
    if (-not (Test-RetentionAncestry $Path)) { return 'reparse point in candidate ancestry' }
    foreach ($entry in @(Get-ChildItem -LiteralPath $Path -Force)) {
        if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return 'reparse point in candidate folder' }
    }
    return ''
}
function Get-CandidateTrimTargets([string]$Path) {
    foreach ($name in @('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck')) {
        $target = Join-Path $Path $name
        if (Test-Path -LiteralPath $target -PathType Leaf) { Get-Item -LiteralPath $target -Force }
    }
}
function Remove-CandidateLargeFiles([string]$Path, [string]$OwnerText) {
    $unsafe = Get-CandidateTrimUnsafeReason $Path
    if ($unsafe) { throw "Safety recheck refused candidate trim: $unsafe" }
    if (Test-RetentionProtected $Path) { throw 'Candidate is protected' }
    foreach ($target in @(Get-CandidateTrimTargets $Path)) {
        if (-not (Test-RetentionOwnerInactive $OwnerText)) { throw 'Owner PID became active' }
        $unsafe = Get-CandidateTrimUnsafeReason $Path
        if ($unsafe) { throw "Candidate changed during trim: $unsafe" }
        $current = Get-Item -LiteralPath $target.FullName -Force
        if ($current.PSIsContainer -or ($current.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Candidate binary changed during trim'
        }
        # Literal, exact two filenames only; never recurse or delete the folder.
        Remove-Item -LiteralPath $current.FullName -Force
    }
}
function Remove-RetentionFlatFolder([string]$Path, [string]$Kind) {
    $unsafe = Get-RetentionUnsafeReason $Path $Kind
    if ($unsafe) { throw "Safety recheck refused deletion: $unsafe" }
    if (Test-RetentionProtected $Path) { throw 'Safety recheck found a protected path' }
    # No recursive delete: even a new/renamed child directory cannot be followed.
    foreach ($file in @(Get-ChildItem -LiteralPath $Path -Force)) {
        if (-not (Test-RetentionAncestry $Path)) { throw 'Directory ancestry changed during deletion' }
        $current = Get-Item -LiteralPath $file.FullName -Force
        if ($current.PSIsContainer -or ($current.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'Artifact entry changed during deletion'
        }
        Remove-Item -LiteralPath $current.FullName -Force
    }
    # Directory.Delete(false) refuses a nonempty directory, unlike a recursive
    # Remove-Item prompt/fallback. The ancestry is checked once more first.
    if (-not (Test-RetentionAncestry $Path)) { throw 'Directory ancestry changed before final deletion' }
    [System.IO.Directory]::Delete($Path, $false)
}

$rootPath = Get-FullRetentionPath $PackageRoot
if ((Split-Path -Leaf $rootPath) -ne '_package') { throw 'PackageRoot must be a project _package directory' }
if (-not (Test-Path -LiteralPath $rootPath)) {
    if ($Json) { '[]' }
    return
}
if (-not (Test-Path -LiteralPath $rootPath -PathType Container) -or -not (Test-RetentionAncestry $rootPath)) {
    throw 'PackageRoot is not a regular directory with non-linked ancestry'
}
$script:RetentionProtected = @($ProtectPath | Where-Object { $_ } | ForEach-Object { Get-FullRetentionPath $_ })
# Preserve observable running executables. A child game may outlive its build
# owner PID; a game with an unreadable Path therefore blocks ALL artifact cleanup.
# Any live Godot engine also blocks cleanup: --main-pack may load another folder.
$script:RetentionProcessUnsafeReason = ''
foreach ($process in @(Get-Process -ErrorAction SilentlyContinue)) {
    $isGame = $process.ProcessName -like 'cow_chase_horse*'
    if ($process.ProcessName -like 'Godot*') {
        $script:RetentionProcessUnsafeReason = 'running Godot engine may be using artifact packs; cleanup deferred'
    }
    try {
        if ($process.Path) {
            $processPath = Get-FullRetentionPath $process.Path
            if ($processPath.StartsWith($rootPath + '\', [StringComparison]::OrdinalIgnoreCase)) {
                $script:RetentionProtected += $processPath
            }
        } elseif ($isGame) {
            $script:RetentionProcessUnsafeReason = 'running game path cannot be observed; artifact cleanup deferred'
        }
    } catch {
        if ($isGame) { $script:RetentionProcessUnsafeReason = 'running game path cannot be observed; artifact cleanup deferred' }
    }
}
$lockPath = Join-Path (Split-Path -Parent $rootPath) '.build_package.lock'
$ownedLock = $null
$records = @()
$results = @()
try {
    if ($Apply) {
        if ($null -ne $PublishLock) {
            if (-not $PublishLock.CanWrite -or (Get-FullRetentionPath $PublishLock.Name) -ne $lockPath) {
                throw 'The supplied publisher lock does not match PackageRoot'
            }
        } else {
            $ownedLock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate,
                [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        }
    }
    $directories = @(Get-ChildItem -LiteralPath $rootPath -Directory -Force)
    foreach ($directory in $directories) {
        if (($directory.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            $results += Get-RetentionResult 'Unknown' $directory.FullName 'Skipped' 'reparse point'
            continue
        }
        if ($directory.Name -eq '_backups') {
            foreach ($backup in @(Get-ChildItem -LiteralPath $directory.FullName -Directory -Force)) {
                $time = Get-RetentionTagTime $backup.Name
                if ($null -ne $time) {
                    $records += [pscustomobject]@{ Kind = 'Backup'; Path = $backup.FullName; SortUtc = $time; Owner = '' }
                } else {
                    $results += Get-RetentionResult 'Unknown' $backup.FullName 'Skipped' 'unrecognized backup name'
                }
            }
            continue
        }
        $kind = 'Unknown'; $time = $null; $ownerText = ''
        if ($directory.Name -match '^_(candidate|root_stage)_(b\d{8}_\d{6}_(\d+))$') {
            $kind = if ($Matches[1] -eq 'candidate') { 'Candidate' } else { 'RootStage' }
            $ownerText = $Matches[3]
            $time = Get-RetentionTagTime $Matches[2]
        } elseif ($directory.Name -match '^\._(.+)_stage_(b\d{8}_\d{6}_(\d+))$') {
            # Only immediate children of the local _package tree; never Desktop.
            $kind = 'PublishStage'
            $ownerText = $Matches[3]
            $time = Get-RetentionTagTime $Matches[2]
        } elseif ($directory.Name -match '^(.+)\.previous\.(b\d{8}_\d{6}_\d+)$') {
            $baseName = $Matches[1]; $tag = $Matches[2]
            if (Test-RetentionExe $directory.FullName) {
                $managedTime = Get-ManagedReleaseTime $directory.FullName
                if ($null -ne $managedTime -or $null -ne (Get-LegacyReleaseTime $baseName)) {
                    $kind = 'Previous'; $time = Get-RetentionTagTime $tag
                }
            }
        } elseif (Test-RetentionExe $directory.FullName) {
            $time = Get-ManagedReleaseTime $directory.FullName
            if ($null -eq $time) { $time = Get-LegacyReleaseTime $directory.Name }
            if ($null -ne $time) { $kind = 'Release' }
        }
        if ($kind -eq 'Unknown' -or $null -eq $time) {
            $results += Get-RetentionResult 'Unknown' $directory.FullName 'Skipped' 'unrecognized artifact folder'
        } else {
            $records += [pscustomobject]@{ Kind = $kind; Path = $directory.FullName; SortUtc = $time; Owner = $ownerText }
        }
    }
    $eligible = @()
    foreach ($record in $records) {
        if ($script:RetentionProcessUnsafeReason) {
            $results += Get-RetentionResult $record.Kind $record.Path 'Skipped' $script:RetentionProcessUnsafeReason
            continue
        }
        $trimOnly = $record.Kind -eq 'Candidate' -or $record.Kind -eq 'PublishStage'
        if ($trimOnly) {
            # Every candidate/publish stage preserves diagnostics, unknown binaries
            # and all data; only the exact packager EXE/PCK may ever be trimmed.
            $unsafe = Get-CandidateTrimUnsafeReason $record.Path
        } else { $unsafe = Get-RetentionUnsafeReason $record.Path $record.Kind }
        if ($unsafe) {
            $results += Get-RetentionResult $record.Kind $record.Path 'Skipped' $unsafe
        } else {
            $record | Add-Member -NotePropertyName TrimOnly -NotePropertyValue $trimOnly
            $eligible += $record
        }
    }
    $remove = @()
    $keepCounts = @{ Backup = $KeepBackups; Release = $KeepReleases; Previous = $KeepPrevious }
    foreach ($kind in @('Backup', 'Release', 'Previous')) {
        $group = @($eligible | Where-Object { $_.Kind -eq $kind } | Sort-Object SortUtc, Path -Descending)
        $protected = @($group | Where-Object { Test-RetentionProtected $_.Path })
        foreach ($record in $protected) { $results += Get-RetentionResult $kind $record.Path 'Kept' 'protected path or running executable' }
        $slots = [Math]::Max(0, $keepCounts[$kind] - $protected.Count)
        foreach ($record in @($group | Where-Object { -not (Test-RetentionProtected $_.Path) })) {
            if ($slots -gt 0) {
                $results += Get-RetentionResult $kind $record.Path 'Kept' ("within latest-{0} retention" -f $keepCounts[$kind])
                $slots--
            } else { $remove += $record }
        }
    }
    $cutoff = [datetime]::UtcNow.AddHours(-$StaleHours)
    foreach ($record in @($eligible | Where-Object { $_.Kind -in @('Candidate', 'RootStage', 'PublishStage') })) {
        $folder = Get-Item -LiteralPath $record.Path -Force
        $recentEntry = @((Get-ChildItem -LiteralPath $record.Path -Force) | Where-Object {
            $_.CreationTimeUtc -ge $cutoff -or $_.LastWriteTimeUtc -ge $cutoff
        }).Count -gt 0
        if (Test-RetentionProtected $record.Path) {
            $results += Get-RetentionResult $record.Kind $record.Path 'Kept' 'protected path or running executable'
        } elseif ($record.SortUtc -ge $cutoff -or $folder.CreationTimeUtc -ge $cutoff -or
                $folder.LastWriteTimeUtc -ge $cutoff -or $recentEntry) {
            $results += Get-RetentionResult $record.Kind $record.Path 'Kept' ("not older than {0} hours" -f $StaleHours)
        } elseif (-not (Test-RetentionOwnerInactive $record.Owner)) {
            $results += Get-RetentionResult $record.Kind $record.Path 'Kept' 'owner PID is alive or cannot be checked'
        } elseif ($record.TrimOnly -and @(Get-CandidateTrimTargets $record.Path).Count -eq 0) {
            $results += Get-RetentionResult $record.Kind $record.Path 'Kept' 'candidate data retained; no large binaries remain'
        } else { $remove += $record }
    }
    foreach ($record in $remove) {
        if (-not $Apply) {
            if ($record.TrimOnly) {
                $results += Get-RetentionResult $record.Kind $record.Path 'WouldTrim' 'only top-level candidate exe/pck; all data retained'
            } else {
                $results += Get-RetentionResult $record.Kind $record.Path 'WouldRemove' 'exceeds retention or stale inactive staging'
            }
            continue
        }
        try {
            if ($record.Kind -in @('Candidate', 'RootStage', 'PublishStage') -and
                    -not (Test-RetentionOwnerInactive $record.Owner)) { throw 'Owner PID became active' }
            if ($record.TrimOnly) {
                Remove-CandidateLargeFiles $record.Path $record.Owner
                $results += Get-RetentionResult $record.Kind $record.Path 'Trimmed' 'removed only top-level candidate exe/pck; all data retained'
            } else {
                Remove-RetentionFlatFolder $record.Path $record.Kind
                $results += Get-RetentionResult $record.Kind $record.Path 'Removed' 'bounded artifact retention'
            }
        } catch {
            $results += Get-RetentionResult $record.Kind $record.Path 'Failed' $_.Exception.Message
            $warningText = "[retention] Kept remaining files at $($record.Path): $($_.Exception.Message)"
            if ($Json) { [Console]::Error.WriteLine($warningText) }
            else { Write-Warning $warningText -WarningAction Continue }
        }
    }
    if ($Json) { return (ConvertTo-Json -InputObject @($results) -Depth 4 -Compress) }
    return $results
} finally {
    if ($null -ne $ownedLock) { $ownedLock.Dispose() }
}
