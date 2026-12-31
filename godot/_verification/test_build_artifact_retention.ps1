<#
Isolated tiny fixtures only. Never exports/builds/launches the game or runs the
packager: AST-extracted maintenance adapters use a mocked native command only.
Fixtures live in project _maintenance/retention-test and are removed in finally.
Works with Windows PowerShell 5.1 and PowerShell 7.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$helper = Join-Path $PSScriptRoot 'build_artifact_retention.ps1'
$packager = Join-Path (Split-Path -Parent $PSScriptRoot) 'build_package.ps1'
$projectRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$base = Join-Path $projectRoot '_maintenance\retention-test'
$baseExisted = Test-Path -LiteralPath $base
$fixture = Join-Path $base ([guid]::NewGuid().ToString('N'))
$script:Checks = 0
$links = @()
$lock = $null
$fileLock = $null
$global:RetentionTestProcessSnapshot = @()
$script:MockExit = 0
# Fixture process snapshots are controlled, so the user's running game cannot
# make tests modify/check real artifacts. Owner PID checks still use the real OS.
function Get-Process {
    [CmdletBinding()]
    param([int]$Id)
    if ($PSBoundParameters.ContainsKey('Id')) {
        Microsoft.PowerShell.Management\Get-Process -Id $Id -ErrorAction $ErrorActionPreference
    } else { return $global:RetentionTestProcessSnapshot }
}
function Invoke-Native {
    param([string]$FilePath, [string[]]$Arguments)
    $script:CapturedCommand = $FilePath
    $script:CapturedArguments = @($Arguments)
    $script:NativeExitCode = $script:MockExit
    return 'fixture maintenance output; no real supervisor executed'
}

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "ASSERTION FAILED: $Message" }
    $script:Checks++
}
function New-TinyFile([string]$Path, [string]$Text = 'fixture', [switch]$Bom) {
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding($Bom.IsPresent)))
}
function New-TinyFolder([string]$Path) {
    $null = New-Item -ItemType Directory -Path $Path -Force
    return $Path
}
function New-TinyArtifact([string]$Parent, [string]$Name, [datetime]$Published = [datetime]::MinValue) {
    $path = New-TinyFolder (Join-Path $Parent $Name)
    New-TinyFile (Join-Path $path 'cow_chase_horse_godot.exe') 'not an executable'
    if ($Published -ne [datetime]::MinValue) {
        $marker = [ordered]@{
            schemaVersion = 1; managedBy = 'cow_chase_horse.build_package'; kind = 'release'
            tag = ('b{0}_1234' -f $Published.ToLocalTime().ToString('yyyyMMdd_HHmmss'))
            publishedUtc = $Published.ToUniversalTime().ToString('o')
        }
        New-TinyFile (Join-Path $path '.build-artifact.json') ($marker | ConvertTo-Json)
    }
    return $path
}
function Set-OldTinyTree([string]$Path, [datetime]$Time) {
    foreach ($entry in @(Get-ChildItem -LiteralPath $Path -Force)) {
        $entry.CreationTimeUtc = $Time
        $entry.LastWriteTimeUtc = $Time
    }
    $directory = Get-Item -LiteralPath $Path -Force
    $directory.CreationTimeUtc = $Time
    $directory.LastWriteTimeUtc = $Time
}
function Get-TestResult($Results, [string]$Path) {
    return @($Results | Where-Object { $_.Path -eq $Path })
}
function Assert-Action($Results, [string]$Path, [string]$Action) {
    $rows = @(Get-TestResult $Results $Path)
    Assert-True ($rows.Count -eq 1 -and $rows[0].Action -eq $Action) "Expected $Action for $Path"
}

try {
    # Parse/BOM checks never execute the packager or any existing verification tool.
    foreach ($path in @($packager, $helper, $PSCommandPath)) {
        $bytes = [System.IO.File]::ReadAllBytes($path)
        Assert-True ($bytes.Length -gt 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) "UTF-8 BOM: $path"
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        Assert-True ($errors.Count -eq 0) "PowerShell syntax: $path"
        if ($path -eq $packager) { $buildAst = $ast }
    }
    Assert-True ($buildAst.Extent.Text.Contains('$Name = "cow_chase_horse_latest"')) 'Fixed default release name'
    $calls = @($buildAst.FindAll({ param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and $node.Extent.Text.StartsWith('& $ArtifactRetention ')
    }, $true))
    Assert-True ($calls.Count -eq 1) 'Exactly one automatic retention call'
    $innerTry = $calls[0].Parent
    while ($null -ne $innerTry -and $innerTry -isnot [System.Management.Automation.Language.TryStatementAst]) { $innerTry = $innerTry.Parent }
    Assert-True ($null -ne $innerTry -and $innerTry.CatchClauses.Count -eq 1) 'Retention has an independent catch'
    Assert-True ($innerTry.CatchClauses[0].Extent.Text.Contains('Write-Warning') -and
        -not $innerTry.CatchClauses[0].Extent.Text.Contains('throw')) 'Retention errors cannot reach publisher rollback'
    $outerTry = $innerTry.Parent
    while ($null -ne $outerTry -and $outerTry -isnot [System.Management.Automation.Language.TryStatementAst]) { $outerTry = $outerTry.Parent }
    Assert-True ($null -ne $outerTry -and $null -ne $outerTry.Finally -and
        $outerTry.Finally.Extent.Text.Contains('$LockStream.Dispose()')) 'Retention remains inside the publisher lock'
    Assert-True ($outerTry.Body.Extent.Text.IndexOf('Move-Item $PublishStage $OutDir') -lt
        $outerTry.Body.Extent.Text.IndexOf('& $ArtifactRetention ')) 'Retention follows successful directory publication'
    Assert-True ($outerTry.CatchClauses[0].Extent.Text.Contains('Move-Item $PublishBackup $OutDir')) 'Publish rollback is preserved'
    Assert-True ($calls[0].Extent.Text.Contains('@RetentionSettings')) 'Publisher passes strictly read policy retention settings'
    $preCalls = @($buildAst.FindAll({ param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-SpaceGuard' -and
            $node.Extent.Text.Contains("-Phase 'pre-build'")
    }, $true))
    $postCalls = @($buildAst.FindAll({ param($node)
        $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Invoke-SpaceGuardPostBuild'
    }, $true))
    Assert-True ($preCalls.Count -eq 1 -and $postCalls.Count -eq 1) 'Exactly one automatic pre/post supervisor adapter call'
    $buildText = $buildAst.Extent.Text
    Assert-True ($preCalls[0].Extent.StartOffset -gt $buildText.IndexOf('if (-not $pyCmd)')) 'Pre maintenance follows Python probe'
    Assert-True ($preCalls[0].Extent.StartOffset -lt $buildText.IndexOf('$quickOut = Invoke-Native')) 'Pre maintenance precedes source smoke gate'
    Assert-True ($preCalls[0].Extent.StartOffset -lt $buildText.IndexOf('[System.IO.File]::WriteAllText($StampPath')) 'Pre maintenance precedes build-stamp mutation'
    Assert-True ($preCalls[0].Extent.Text.Contains('-OutputDirectory $OutDir')) 'Pre maintenance audits the selected output disk/history'
    $preTry = $preCalls[0].Parent
    while ($null -ne $preTry -and $preTry -isnot [System.Management.Automation.Language.TryStatementAst]) { $preTry = $preTry.Parent }
    Assert-True ($preTry.Body.Extent.Text.Contains('exit $spaceGuardExit') -and $preTry.CatchClauses[0].Extent.Text.Contains('exit 1')) 'Pre maintenance fails closed'
    Assert-True ($preTry.Body.Extent.Text.IndexOf('Get-SpaceGuardRetentionPolicy') -gt $preTry.Body.Extent.Text.IndexOf('exit $spaceGuardExit')) 'Raw policy is read only after validated pre maintenance succeeds'
    Assert-True ($postCalls[0].Extent.StartOffset -gt $outerTry.Extent.EndOffset) 'Post maintenance is outside publisher lock and rollback'
    Assert-True ($postCalls[0].Extent.StartOffset -gt $buildText.LastIndexOf('if (Test-Path $CandidateDir)')) 'Post maintenance follows candidate cleanup'
    Assert-True ($postCalls[0].Extent.StartOffset -gt $buildText.LastIndexOf('if (Test-Path $RootStage)')) 'Post maintenance follows root-stage cleanup'
    Assert-True ($postCalls[0].Extent.Text.Contains('$RootBackup') -and $postCalls[0].Extent.Text.Contains('$PublishBackup') -and
        $postCalls[0].Extent.Text.Contains('-OutputDirectory $OutDir')) 'Post maintenance protects current outputs and rollback backups'
    Assert-True ($buildText.TrimEnd().EndsWith('exit 0')) 'Successful publish explicitly keeps successful exit status'
    $adapterFunctions = @($buildAst.FindAll({ param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $node.Name -in @('Invoke-SpaceGuard', 'Get-SpaceGuardRetentionPolicy', 'Invoke-SpaceGuardPostBuild')
    }, $true))
    Assert-True ($adapterFunctions.Count -eq 3) 'Only three maintenance adapter function definitions are extracted'
    $adapterSource = ($adapterFunctions | ForEach-Object { $_.Extent.Text }) -join "`n"
    . ([scriptblock]::Create($adapterSource))

    $null = New-TinyFolder $fixture
    $adapterFolder = New-TinyFolder (Join-Path $fixture 'adapter')
    $fakeSupervisor = Join-Path $adapterFolder 'mock_space_guard.py'
    New-TinyFile $fakeSupervisor '# Fixture sentinel, never executed.'
    $policyPath = Join-Path $adapterFolder 'policy.json'
    $validPolicyText = '{"schema_version":1,"retention":{"backups":3,"releases":4,"previous":5,"stale_hours":48},"thresholds":{"project_warn_gib":4,"project_stop_gib":8,"artifacts_warn_gib":1.5,"artifacts_stop_gib":3,"min_free_gib":4,"warn_free_gib":10},"caches":{"min_age_days":7,"max_bytes_per_run":268435456},"reports":{"keep":5},"compression":{"min_bytes":1048576,"max_bytes_per_run":536870912}}'
    New-TinyFile $policyPath $validPolicyText
    $settings = Get-SpaceGuardRetentionPolicy -PolicyPath $policyPath
    Assert-True ($settings.KeepBackups -eq 3 -and $settings.KeepReleases -eq 4 -and
        $settings.KeepPrevious -eq 5 -and $settings.StaleHours -eq 48) 'Adapter maps all four validated retention values'
    foreach ($badText in @(
        $validPolicyText.Replace('"schema_version":1', '"schema_version":"1"'),
        $validPolicyText.Replace('"schema_version":1', '"schema_version":true'),
        $validPolicyText.Replace('"backups":3', '"backups":"3"'),
        $validPolicyText.Replace('"backups":3', '"backups":true'),
        $validPolicyText.Replace('"backups":3', '"backups":3.5'),
        $validPolicyText.Replace('"backups":3', '"backups":0'),
        $validPolicyText.Replace('"releases":4', '"releases":11'),
        $validPolicyText.Replace('"previous":5', '"previous":0'),
        $validPolicyText.Replace('"stale_hours":48', '"stale_hours":23'),
        $validPolicyText.Replace('"stale_hours":48', '"stale_hours":8761'),
        '{"schema_version":1,"retention":{}}', 'not JSON'
    )) {
        New-TinyFile $policyPath $badText
        $rejected = $false
        try { $null = Get-SpaceGuardRetentionPolicy -PolicyPath $policyPath } catch { $rejected = $true }
        Assert-True $rejected 'Changed/weakly typed/dangerous policy retention is rejected'
    }
    New-TinyFile $policyPath $validPolicyText
    $mockOutDir = Join-Path $adapterFolder 'selected output'
    $mockProtect = @((Join-Path $adapterFolder 'current release'), (Join-Path $adapterFolder 'rollback'))
    $script:MockExit = 0
    $code = Invoke-SpaceGuard -PythonCommand 'py' -SupervisorPath $fakeSupervisor -Phase 'pre-build' -OutputDirectory $mockOutDir
    $expectedArgs = @('-3', '-B', $fakeSupervisor, 'auto', '--phase', 'pre-build', '--reserve-gib', '1.5', '--output-dir', $mockOutDir)
    Assert-True ($code -eq 0 -and $script:CapturedCommand -eq 'py' -and
        ($script:CapturedArguments -join '|') -eq ($expectedArgs -join '|')) 'py adapter uses Python 3, no bytecode, pre reserve and output disk audit'
    $code = Invoke-SpaceGuard -PythonCommand 'python' -SupervisorPath $fakeSupervisor -Phase 'post-build' -OutputDirectory $mockOutDir -ProtectPath $mockProtect
    $expectedArgs = @('-B', $fakeSupervisor, 'auto', '--phase', 'post-build', '--output-dir', $mockOutDir,
        '--protect-path', $mockProtect[0], '--protect-path', $mockProtect[1])
    Assert-True ($code -eq 0 -and $script:CapturedCommand -eq 'python' -and
        ($script:CapturedArguments -join '|') -eq ($expectedArgs -join '|')) 'python adapter post uses separate protected paths and no build reserve'
    $missingRejected = $false
    try { $null = Invoke-SpaceGuard -PythonCommand 'py' -SupervisorPath (Join-Path $adapterFolder 'missing.py') -Phase 'pre-build' } catch { $missingRejected = $true }
    Assert-True $missingRejected 'Missing supervisor cannot silently disable pre-build safety'
    foreach ($exitCode in @(2, 3)) {
        $script:MockExit = $exitCode
        $warningRows = @(& { Invoke-SpaceGuardPostBuild -PythonCommand 'py' -SupervisorPath $fakeSupervisor -OutputDirectory $mockOutDir -ProtectPath $mockProtect } 3>&1)
        Assert-True (@($warningRows | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }).Count -eq 1) 'Post quota/low-space failure is warning only'
    }
    $warningRows = @(& { Invoke-SpaceGuardPostBuild -PythonCommand 'py' -SupervisorPath (Join-Path $adapterFolder 'missing.py') } 3>&1)
    Assert-True (@($warningRows | Where-Object { $_ -is [System.Management.Automation.WarningRecord] }).Count -eq 1) 'Missing post supervisor is warning only'
    # Run ONLY the extracted pre-check block in an isolated child interpreter;
    # an exit cannot terminate this test, and no quick/build command is present.
    $runner = Join-Path $adapterFolder 'pre-adapter-fixture.ps1'
    $marker = Join-Path $adapterFolder 'passed-pre-check.txt'
    foreach ($exitCode in @(0, 2, 3)) {
        if (Test-Path -LiteralPath $marker) { Remove-Item -LiteralPath $marker -Force }
        $runnerText = $adapterSource + "`n" + ((@(
            '$ErrorActionPreference = ''Stop''',
            ('function Invoke-Native { param([string]$FilePath, [string[]]$Arguments) $script:NativeExitCode = ' + $exitCode + '; return ''mock supervisor only'' }'),
            ('$pyCmd = ''py''; $SpaceGuard = ''' + $fakeSupervisor.Replace("'", "''") + ''''),
            ('$SpaceGuardPolicy = ''' + $policyPath.Replace("'", "''") + ''''),
            ('$LogDir = ''' + $adapterFolder.Replace("'", "''") + '''; $OutDir = ''fixture-output'''),
            $preTry.Extent.Text,
            ('[System.IO.File]::WriteAllText(''' + $marker.Replace("'", "''") + ''', ''passed'')'),
            'exit 0'
        )) -join "`n")
        New-TinyFile $runner $runnerText -Bom
        $runnerOutput = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner 2>&1)
        Assert-True ($LASTEXITCODE -eq $exitCode) ('Extracted pre gate preserves supervisor exit ' + $exitCode + ': ' + ($runnerOutput -join '; '))
        Assert-True ((Test-Path -LiteralPath $marker) -eq ($exitCode -eq 0)) 'Failed pre gate cannot continue to later build work'
    }
    $script:MockExit = 0
    $fakeProject = New-TinyFolder (Join-Path $fixture 'godot')
    $package = New-TinyFolder (Join-Path $fakeProject '_package')
    # Verify PS5.1 -File default path resolution using a COPY in the fake project,
    # never defaulting a test invocation to the real project _package.
    $fakeVerification = New-TinyFolder (Join-Path $fakeProject '_verification')
    $helperCopy = Join-Path $fakeVerification 'build_artifact_retention.ps1'
    Copy-Item -LiteralPath $helper -Destination $helperCopy
    $defaultOutput = @(& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $helperCopy 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) ('PS5.1 -File no-argument dry-run: ' + ($defaultOutput -join '; '))
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $fakeProject '.build_package.lock'))) 'No-argument dry-run remains read-only'
    $backups = New-TinyFolder (Join-Path $package '_backups')
    $outside = New-TinyFolder (Join-Path $fixture 'outside-package')
    $guard = Join-Path $outside 'guard.txt'; New-TinyFile $guard 'outside sentinel'
    $old = [datetime]::UtcNow.AddDays(-10)
    $deadOwner = 2147483647
    Assert-True (-not (Get-Process -Id $deadOwner -ErrorAction SilentlyContinue)) 'Fixture PID is inactive'
    $backupPaths = @(); $legacyPaths = @(); $managedPaths = @(); $previousPaths = @()
    for ($i = 0; $i -lt 4; $i++) {
        $time = $old.AddHours($i)
        $tag = 'b{0}_{1}' -f $time.ToLocalTime().ToString('yyyyMMdd_HHmmss'), (1000 + $i)
        $backupPaths += New-TinyArtifact $backups $tag
        $legacyPaths += New-TinyArtifact $package ('cow_chase_horse_' + $time.ToLocalTime().ToString('yyyyMMdd_HHmm'))
        $previousPaths += New-TinyArtifact $package ("custom_$i.previous.$tag") $time
    }
    for ($i = 0; $i -lt 3; $i++) {
        $managedPaths += New-TinyArtifact $package "custom_release_$i" $old.AddDays(1).AddHours($i)
    }
    # Protect old paths deliberately: protection must win over chronological sorting.
    $protectedCandidateTag = 'b{0}_{1}' -f $old.AddHours(-5).ToLocalTime().ToString('yyyyMMdd_HHmmss'), $deadOwner
    $protectedCandidate = New-TinyArtifact $package ("_candidate_$protectedCandidateTag")
    Set-OldTinyTree $protectedCandidate $old
    $protected = @($backupPaths[0], (Join-Path $managedPaths[0] 'cow_chase_horse_godot.exe'), $previousPaths[0], $protectedCandidate)
    $staleTag = 'b{0}_{1}' -f $old.AddHours(-4).ToLocalTime().ToString('yyyyMMdd_HHmmss'), $deadOwner
    $staleCandidate = New-TinyArtifact $package "_candidate_$staleTag"
    $uniqueExe = Join-Path $staleCandidate 'other_unique.exe'; New-TinyFile $uniqueExe 'unique binary'
    $diagnosticLog = Join-Path $staleCandidate 'diagnostic.log'; New-TinyFile $diagnosticLog 'keep diagnostic'
    Set-OldTinyTree $staleCandidate $old
    $staleStage = New-TinyArtifact $package "_root_stage_$staleTag"; Set-OldTinyTree $staleStage $old
    $liveTag = 'b{0}_{1}' -f $old.AddHours(-3).ToLocalTime().ToString('yyyyMMdd_HHmmss'), $PID
    $liveCandidate = New-TinyArtifact $package "_candidate_$liveTag"
    New-TinyFile (Join-Path $liveCandidate 'live.cfg') '[save]'
    New-TinyFile (Join-Path $liveCandidate 'cow_chase_horse_godot.pck') 'tiny pack'
    $null = New-TinyFolder (Join-Path $liveCandidate 'feedback-pack')
    Set-OldTinyTree $liveCandidate $old
    $freshTag = 'b{0}_{1}' -f ([datetime]::Now.ToString('yyyyMMdd_HHmmss')), $deadOwner
    $freshCandidate = New-TinyArtifact $package "_candidate_$freshTag"
    New-TinyFile (Join-Path $freshCandidate 'fresh.cfg') '[save]'
    New-TinyFile (Join-Path $freshCandidate 'cow_chase_horse_godot.pck') 'tiny pack'
    $null = New-TinyFolder (Join-Path $freshCandidate 'locale')
    $recentFileTag = 'b{0}_{1}' -f $old.AddHours(-2).ToLocalTime().ToString('yyyyMMdd_HHmmss'), $deadOwner
    $recentFileCandidate = New-TinyArtifact $package "_candidate_$recentFileTag"; Set-OldTinyTree $recentFileCandidate $old
    (Get-Item -LiteralPath (Join-Path $recentFileCandidate 'cow_chase_horse_godot.exe')).LastWriteTimeUtc = [datetime]::UtcNow
    $cfgTag = 'b{0}_{1}' -f $old.AddHours(-1).ToLocalTime().ToString('yyyyMMdd_HHmmss'), $deadOwner
    $cfgCandidate = New-TinyArtifact $package "_candidate_$cfgTag"
    New-TinyFile (Join-Path $cfgCandidate 'cow_chase_horse_godot.pck') 'tiny pack'
    New-TinyFile (Join-Path $cfgCandidate 'audio.cfg') '[audio]'
    New-TinyFile (Join-Path $cfgCandidate 'source.gd') 'extends Node'
    $feedback = New-TinyFolder (Join-Path $cfgCandidate 'feedback-pack')
    New-TinyFile (Join-Path $feedback 'keep.cfg') '[feedback]'
    $candidateDataPaths = @((Join-Path $cfgCandidate 'audio.cfg'), (Join-Path $cfgCandidate 'source.gd'), (Join-Path $feedback 'keep.cfg'))
    $candidateDataHashes = @($candidateDataPaths | ForEach-Object { (Get-FileHash -LiteralPath $_).Hash })
    Set-OldTinyTree $cfgCandidate $old
    $cfgRelease = New-TinyArtifact $package 'release_with_save' $old.AddDays(-1)
    New-TinyFile (Join-Path $cfgRelease 'progress.cfg') '[save]'
    $sourceBackup = New-TinyArtifact $backups ('b{0}_3000' -f $old.AddDays(-1).ToLocalTime().ToString('yyyyMMdd_HHmmss'))
    New-TinyFile (Join-Path $sourceBackup 'source.gd') 'extends Node'
    $notesBackup = New-TinyArtifact $backups ('b{0}_3001' -f $old.AddDays(-2).ToLocalTime().ToString('yyyyMMdd_HHmmss'))
    New-TinyFile (Join-Path $notesBackup 'notes.txt') 'user notes'
    $nestedRelease = New-TinyArtifact $package 'release_with_unknown_child' $old.AddDays(-1)
    $null = New-TinyFolder (Join-Path $nestedRelease 'unknown-user-directory')
    $unknown = New-TinyArtifact $package 'unmanaged_custom_name'
    $badMarker = New-TinyArtifact $package 'unmanaged_bad_marker'
    New-TinyFile (Join-Path $badMarker '.build-artifact.json') '{"schemaVersion":1,"managedBy":"other"}'
    $invalidDate = New-TinyArtifact $backups 'b20261340_990000_4000'
    $invalidRelease = New-TinyArtifact $package 'cow_chase_horse_20261340_9900'
    $logs = New-TinyFolder (Join-Path $package '_logs'); New-TinyFile (Join-Path $logs 'tool.py') 'print(1)'
    $scratch = New-TinyFolder (Join-Path $package '_export_tmp'); New-TinyFile (Join-Path $scratch 'keep.txt') 'scratch'
    $publishStage = New-TinyArtifact $package "._custom_stage_$staleTag"
    New-TinyFile (Join-Path $publishStage 'cow_chase_horse_godot.pck') 'tiny stage pack'
    $publishData = @((Join-Path $publishStage 'stage.log'), (Join-Path $publishStage 'audio.cfg'),
        (Join-Path $publishStage 'other.exe'), (Join-Path $publishStage 'source.gd'))
    foreach ($path in $publishData) { New-TinyFile $path 'stage user data' }
    $publishChild = New-TinyFolder (Join-Path $publishStage 'feedback')
    $publishChildData = Join-Path $publishChild 'keep.cfg'; New-TinyFile $publishChildData '[stage save]'
    $publishData += $publishChildData
    $publishHashes = @($publishData | ForEach-Object { (Get-FileHash -LiteralPath $_).Hash })
    Set-OldTinyTree $publishStage $old
    $livePublishStage = New-TinyArtifact $package "._live_stage_$liveTag"; Set-OldTinyTree $livePublishStage $old
    $freshPublishStage = New-TinyArtifact $package "._fresh_stage_$freshTag"
    $protectedPublishStage = New-TinyArtifact $package "._protected_stage_$staleTag"; Set-OldTinyTree $protectedPublishStage $old
    $protected += $protectedPublishStage
    $recentPublishStage = New-TinyArtifact $package "._recent_stage_$staleTag"; Set-OldTinyTree $recentPublishStage $old
    New-TinyFile (Join-Path $recentPublishStage 'recent.log') 'fresh log'
    $ageTime = [datetime]::UtcNow.AddHours(-36)
    $ageTag = 'b{0}_{1}' -f $ageTime.ToLocalTime().ToString('yyyyMMdd_HHmmss'), $deadOwner
    $ageCandidate = New-TinyArtifact $package "_candidate_$ageTag"; Set-OldTinyTree $ageCandidate $ageTime
    $ageStage = New-TinyArtifact $package "._age_stage_$ageTag"; Set-OldTinyTree $ageStage $ageTime
    $unknownStage = New-TinyArtifact $package "._invalid_stage_b20261340_990000_$deadOwner"
    $linkedStage = New-TinyArtifact $package "._linked_stage_$staleTag"
    $stageLink = Join-Path $linkedStage 'linked-child'
    $null = New-Item -ItemType Junction -Path $stageLink -Target $outside
    $links += [pscustomobject]@{ Path = $stageLink; Directory = $true }
    Set-OldTinyTree $linkedStage $old

    $junction = Join-Path $package 'cow_chase_horse_20000101_0000'
    $null = New-Item -ItemType Junction -Path $junction -Target $outside
    $links += [pscustomobject]@{ Path = $junction; Directory = $true }
    $linkedProject = New-TinyFolder (Join-Path $fixture 'linked-root')
    $linkedRoot = Join-Path $linkedProject '_package'
    $null = New-Item -ItemType Junction -Path $linkedRoot -Target $package
    $links += [pscustomobject]@{ Path = $linkedRoot; Directory = $true }
    $linkedRejected = $false
    try { $null = & $helper -PackageRoot $linkedRoot -Apply } catch { $linkedRejected = $true }
    Assert-True $linkedRejected 'A linked package root is rejected before deletion'
    $wrongRootRejected = $false
    try { $null = & $helper -PackageRoot $outside -Apply } catch { $wrongRootRejected = $true }
    Assert-True $wrongRootRejected 'A non-_package root is rejected'
    $fileSymlinkBackup = New-TinyArtifact $backups ('b{0}_3002' -f $old.AddDays(-3).ToLocalTime().ToString('yyyyMMdd_HHmmss'))
    $fileSymlink = Join-Path $fileSymlinkBackup 'windows_xinput_bridge.dll'
    $fileSymlinkSupported = $true
    try {
        $null = New-Item -ItemType SymbolicLink -Path $fileSymlink -Target $guard
        $links += [pscustomobject]@{ Path = $fileSymlink; Directory = $false }
    } catch {
        if ($_.CategoryInfo.Category -ne [System.Management.Automation.ErrorCategory]::PermissionDenied) { throw }
        $fileSymlinkSupported = $false
        New-TinyFile (Join-Path $fileSymlinkBackup 'keep.cfg') '[keep]'
        Write-Host 'SKIP: file symbolic-link creation needs administrator privileges; directory junction tests still run.'
    }

    $before = @(Get-ChildItem -LiteralPath $package -Recurse -Force | Select-Object -ExpandProperty FullName | Sort-Object)
    $plan = @(& $helper -PackageRoot $package -ProtectPath $protected)
    $after = @(Get-ChildItem -LiteralPath $package -Recurse -Force | Select-Object -ExpandProperty FullName | Sort-Object)
    Assert-True (($before -join "`n") -eq ($after -join "`n")) 'Default dry-run does not change any fixture entry'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $fakeProject '.build_package.lock'))) 'Dry-run does not create a lock'
    Assert-True (@($plan | Where-Object { $_.Action -eq 'Removed' }).Count -eq 0) 'Dry-run contains no actual deletion'
    foreach ($kind in @('Backup', 'Release', 'Previous')) {
        Assert-True (@($plan | Where-Object { $_.Kind -eq $kind -and $_.Action -eq 'Kept' }).Count -eq 2) "Exactly two eligible $kind folders retained"
    }
    foreach ($path in @($backupPaths[0], $backupPaths[3], $managedPaths[0], $managedPaths[2], $previousPaths[0], $previousPaths[3],
            $protectedCandidate, $liveCandidate, $freshCandidate, $recentFileCandidate)) { Assert-Action $plan $path 'Kept' }
    foreach ($path in @($backupPaths[1], $backupPaths[2], $managedPaths[1], $previousPaths[1], $previousPaths[2],
            $staleStage) + $legacyPaths) { Assert-Action $plan $path 'WouldRemove' }
    Assert-Action $plan $staleCandidate 'WouldTrim'
    Assert-Action $plan $cfgCandidate 'WouldTrim'
    foreach ($path in @($publishStage, $ageStage, $ageCandidate)) { Assert-Action $plan $path 'WouldTrim' }
    Assert-True ((Get-TestResult $plan $publishStage)[0].Kind -eq 'PublishStage') 'Local publish staging naming is recognized explicitly'
    foreach ($path in @($livePublishStage, $freshPublishStage, $protectedPublishStage, $recentPublishStage)) { Assert-Action $plan $path 'Kept' }
    foreach ($path in @($cfgRelease, $sourceBackup, $notesBackup, $nestedRelease, $unknown, $badMarker,
            $invalidDate, $invalidRelease, $logs, $scratch, $unknownStage, $linkedStage, $junction, $fileSymlinkBackup)) { Assert-Action $plan $path 'Skipped' }
    $customPlan = @(& $helper -PackageRoot $package -ProtectPath $protected -KeepBackups 3 -KeepReleases 4 -KeepPrevious 1 -StaleHours 48)
    foreach ($entry in @(@{ Kind = 'Backup'; Count = 3 }, @{ Kind = 'Release'; Count = 4 }, @{ Kind = 'Previous'; Count = 1 })) {
        Assert-True (@($customPlan | Where-Object { $_.Kind -eq $entry.Kind -and $_.Action -eq 'Kept' }).Count -eq $entry.Count) 'Configurable retention counts include protected paths'
    }
    Assert-Action $customPlan $ageCandidate 'Kept'; Assert-Action $customPlan $ageStage 'Kept'
    $maxPlan = @(& $helper -PackageRoot $package -KeepBackups 10 -KeepReleases 10 -KeepPrevious 10 -StaleHours 8760)
    Assert-True (@($maxPlan | Where-Object { $_.Action -eq 'WouldRemove' -or $_.Action -eq 'WouldTrim' }).Count -eq 0) 'Maximum allowed retention and age only keep more artifacts'
    foreach ($badParameters in @(@{ KeepBackups = 0 }, @{ KeepBackups = 11 }, @{ KeepReleases = 0 },
            @{ KeepReleases = 11 }, @{ KeepPrevious = 0 }, @{ KeepPrevious = 11 }, @{ StaleHours = 23 }, @{ StaleHours = 8761 })) {
        $rangeRejected = $false
        try { $null = & $helper -PackageRoot $package -Apply @badParameters } catch { $rangeRejected = $true }
        Assert-True $rangeRejected 'Unsafe public retention bounds are rejected before any fixture cleanup'
    }
    $jsonRows = @(& $helper -PackageRoot $package -ProtectPath $protected -Json)
    Assert-True ($jsonRows.Count -eq 1 -and $jsonRows[0] -is [string] -and $jsonRows[0].StartsWith('[')) 'JSON dry-run emits exactly one JSON array string'
    $decoded = @((ConvertFrom-Json -InputObject $jsonRows[0]))
    Assert-True ($decoded.Count -eq $plan.Count) 'JSON includes the same full plan as object mode'
    Assert-Action $decoded $publishStage 'WouldTrim'
    $emptyPackage = New-TinyFolder (Join-Path (New-TinyFolder (Join-Path $fixture 'empty-godot')) '_package')
    Assert-True ((& $helper -PackageRoot $emptyPackage -Json) -eq '[]') 'Empty package JSON remains an array'
    $absentPackage = Join-Path (Join-Path $fixture 'absent-godot') '_package'
    Assert-True ((& $helper -PackageRoot $absentPackage -Json) -eq '[]') 'Absent package JSON remains an array without creating files'

    # Concurrent/manual cleanup may not bypass the publisher's exclusive lock.
    $lockPath = Join-Path $fakeProject '.build_package.lock'
    $lock = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $busyRejected = $false
    try { $null = & $helper -PackageRoot $package -ProtectPath $protected -Apply } catch { $busyRejected = $true }
    Assert-True $busyRejected 'Standalone Apply refuses an active publisher lock'
    Assert-True (Test-Path -LiteralPath $staleCandidate) 'Lock refusal did not delete a candidate'
    foreach ($snapshot in @(
        [pscustomobject]@{ ProcessName = 'cow_chase_horse_godot'; Path = '' },
        [pscustomobject]@{ ProcessName = 'Godot_v4.7.2-stable_win64_console'; Path = (Join-Path $fixture 'engine.exe') },
        [pscustomobject]@{ ProcessName = 'Godot_v4.7.2-stable_win64_console'; Path = '' }
    )) {
        $global:RetentionTestProcessSnapshot = @($snapshot)
        $guarded = @(& $helper -PackageRoot $package -ProtectPath $protected -Apply -PublishLock $lock)
        Assert-True (@($guarded | Where-Object { $_.Action -in @('Removed', 'Trimmed', 'Failed', 'WouldRemove', 'WouldTrim') }).Count -eq 0) 'Unobservable game or running engine defers ALL artifact mutation'
        Assert-True (@($guarded | Where-Object { $_.Reason -like '*cleanup deferred*' }).Count -gt 0) 'Global process protection supplies an explicit deferred reason'
        foreach ($path in @($backupPaths[1], $managedPaths[1], $previousPaths[1], $staleStage, $staleCandidate, $publishStage)) {
            Assert-Action $guarded $path 'Skipped'
            Assert-True (Test-Path -LiteralPath (Join-Path $path 'cow_chase_horse_godot.exe')) 'Deferred cleanup preserves shared EXE/PCK/DLL artifact folders'
        }
    }
    $global:RetentionTestProcessSnapshot = @([pscustomobject]@{ ProcessName = 'cow_chase_horse_godot'; Path = (Join-Path $backupPaths[1] 'cow_chase_horse_godot.exe') })
    $readableGame = @(& $helper -PackageRoot $package -ProtectPath $protected)
    Assert-Action $readableGame $backupPaths[1] 'Kept'
    Assert-Action $readableGame $staleCandidate 'WouldTrim'
    $global:RetentionTestProcessSnapshot = @()
    $applied = @(& $helper -PackageRoot $package -ProtectPath $protected -Apply -PublishLock $lock)
    Assert-True $lock.CanWrite 'Helper does not dispose the publisher lock'
    $stillExclusive = $false
    try {
        $probe = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $probe.Dispose()
    } catch { $stillExclusive = $true }
    Assert-True $stillExclusive 'Publisher lock remains exclusive after retention'
    foreach ($row in @($plan | Where-Object { $_.Action -eq 'WouldRemove' })) {
        Assert-Action $applied $row.Path 'Removed'
        Assert-True (-not (Test-Path -LiteralPath $row.Path)) 'Apply removed only planned eligible artifacts'
    }
    foreach ($row in @($plan | Where-Object { $_.Action -ne 'WouldRemove' })) {
        Assert-True (Test-Path -LiteralPath $row.Path) 'Apply preserves all kept and skipped directories'
    }
    Assert-Action $applied $cfgCandidate 'Trimmed'
    Assert-Action $applied $staleCandidate 'Trimmed'
    foreach ($path in @($publishStage, $ageStage, $ageCandidate)) { Assert-Action $applied $path 'Trimmed' }
    foreach ($name in @('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck')) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $publishStage $name))) 'Publish stage removes only the exact two large binary names'
    }
    foreach ($path in @($livePublishStage, $freshPublishStage, $protectedPublishStage, $recentPublishStage, $linkedStage)) {
        Assert-True (Test-Path -LiteralPath (Join-Path $path 'cow_chase_horse_godot.exe')) 'Active/fresh/protected/recent/linked publish stage binary is kept'
    }
    $publishHashesAfter = @($publishData | ForEach-Object { (Get-FileHash -LiteralPath $_).Hash })
    Assert-True (($publishHashes -join ',') -eq ($publishHashesAfter -join ',')) 'Publish stage logs/config/source/unknown binary/nested data remain byte-identical'
    Assert-True (Test-Path -LiteralPath $publishChild) 'Publish stage directory and nested feedback are kept'
    Assert-True (Test-Path -LiteralPath $uniqueExe) 'Unknown unique candidate executable is preserved'
    Assert-True (Test-Path -LiteralPath $diagnosticLog) 'Candidate diagnostics are preserved'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $staleCandidate 'cow_chase_horse_godot.exe'))) 'Flat stale candidate trims only its exact exported executable'
    foreach ($name in @('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck')) {
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $cfgCandidate $name))) 'Stale candidate trims only large exact filenames'
        Assert-True (Test-Path -LiteralPath (Join-Path $liveCandidate $name)) 'Live PID candidate binaries remain intact'
        Assert-True (Test-Path -LiteralPath (Join-Path $freshCandidate $name)) 'Fresh candidate binaries remain intact'
    }
    $candidateDataAfter = @($candidateDataPaths | ForEach-Object { (Get-FileHash -LiteralPath $_).Hash })
    Assert-True (($candidateDataHashes -join ',') -eq ($candidateDataAfter -join ',')) 'Candidate config/source/subdirectory contents are unchanged'
    Assert-True (Test-Path -LiteralPath $feedback) 'Candidate unknown child directory is kept'
    if ($fileSymlinkSupported) {
        Assert-True ((Get-FileHash -LiteralPath $guard).Hash -eq (Get-FileHash -LiteralPath $fileSymlink).Hash) 'File symbolic-link target remains unchanged'
    }
    Assert-True ((Get-Item -LiteralPath $guard).Length -eq 16) 'Outside junction target remains unchanged'
    $again = @(& $helper -PackageRoot $package -ProtectPath $protected -Apply -PublishLock $lock)
    Assert-True (@($again | Where-Object { $_.Action -eq 'Removed' -or $_.Action -eq 'Trimmed' -or $_.Action -eq 'Failed' }).Count -eq 0) 'Apply is idempotent'

    # A locked old artifact yields a warning/result, never a terminating failure.
    $blockedBackup = New-TinyArtifact $backups ('b{0}_3003' -f $old.AddDays(-4).ToLocalTime().ToString('yyyyMMdd_HHmmss'))
    $blockedExe = Join-Path $blockedBackup 'cow_chase_horse_godot.exe'
    $fileLock = [System.IO.File]::Open($blockedExe, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
    $failed = @(& $helper -PackageRoot $package -ProtectPath $protected -Apply -PublishLock $lock)
    Assert-Action $failed $blockedBackup 'Failed'
    Assert-True (Test-Path -LiteralPath $blockedExe) 'Locked executable is preserved and no process is stopped'
    $fileLock.Dispose(); $fileLock = $null
    $lock.Dispose(); $lock = $null
    $standalone = @(& $helper -PackageRoot $package -ProtectPath $protected -Apply)
    Assert-Action $standalone $blockedBackup 'Removed'
    $probe = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    $probe.Dispose()
    Assert-True (Test-Path -LiteralPath $guard) 'Outside package sentinel is untouched'
    # Child stdout/stderr separation proves -Json warnings cannot corrupt JSON,
    # even for an undeletable binary. The child uses only this fake package.
    $jsonProject = New-TinyFolder (Join-Path $fixture 'json-godot')
    $jsonPackage = New-TinyFolder (Join-Path $jsonProject '_package')
    $jsonBackups = New-TinyFolder (Join-Path $jsonPackage '_backups')
    $jsonBlocked = $null
    for ($i = 0; $i -lt 3; $i++) {
        $path = New-TinyArtifact $jsonBackups ('b{0}_{1}' -f $old.AddDays(-30).AddHours($i).ToLocalTime().ToString('yyyyMMdd_HHmmss'), (6000 + $i))
        if ($i -eq 0) { $jsonBlocked = $path }
    }
    $fileLock = [System.IO.File]::Open((Join-Path $jsonBlocked 'cow_chase_horse_godot.exe'), [System.IO.FileMode]::Open,
        [System.IO.FileAccess]::Read, [System.IO.FileShare]::None)
    $jsonRunner = Join-Path $adapterFolder 'json-fixture.ps1'
    $jsonStdout = Join-Path $adapterFolder 'json-stdout.txt'
    $jsonStderr = Join-Path $adapterFolder 'json-stderr.txt'
    $jsonRunnerText = @(
        'function Get-Process { [CmdletBinding()] param([int]$Id) if ($PSBoundParameters.ContainsKey(''Id'')) { Microsoft.PowerShell.Management\Get-Process -Id $Id -ErrorAction $ErrorActionPreference } }',
        ('& ''' + $helperCopy.Replace("'", "''") + ''' -PackageRoot ''' + $jsonPackage.Replace("'", "''") + ''' -Apply -Json'),
        'exit 0'
    ) -join "`n"
    New-TinyFile $jsonRunner $jsonRunnerText -Bom
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $jsonRunner 1> $jsonStdout 2> $jsonStderr
        $jsonExit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    $stdoutText = Get-Content -LiteralPath $jsonStdout -Raw
    $stderrText = Get-Content -LiteralPath $jsonStderr -Raw
    Assert-True ($jsonExit -eq 0 -and $stdoutText.Trim().StartsWith('[')) 'JSON child emits a standalone JSON array to stdout'
    $jsonApplied = @((ConvertFrom-Json -InputObject $stdoutText))
    Assert-Action $jsonApplied $jsonBlocked 'Failed'
    Assert-True ($stderrText -like '*retention*Kept remaining files*') 'JSON cleanup warning goes only to stderr'
    Assert-True (-not $stdoutText.Contains('[retention]')) 'JSON stdout never includes warning text'
    Assert-True (Test-Path -LiteralPath (Join-Path $jsonBlocked 'cow_chase_horse_godot.exe')) 'JSON failed cleanup still preserves the locked binary'
    $fileLock.Dispose(); $fileLock = $null
    Write-Host "PASS: $script:Checks assertions; PowerShell $($PSVersionTable.PSVersion); only tiny isolated fixtures used."
} finally {
    Remove-Variable -Name RetentionTestProcessSnapshot -Scope Global -ErrorAction SilentlyContinue
    if ($null -ne $fileLock) { $fileLock.Dispose() }
    if ($null -ne $lock) { $lock.Dispose() }
    # Remove links explicitly without recursion before removing our unique fixture.
    foreach ($link in $links) {
        if (Test-Path -LiteralPath $link.Path) {
            if ($link.Directory) { [System.IO.Directory]::Delete($link.Path, $false) }
            else { [System.IO.File]::Delete($link.Path) }
        }
    }
    if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
    if (-not $baseExisted -and (Test-Path -LiteralPath $base) -and
            @(Get-ChildItem -LiteralPath $base -Force).Count -eq 0) { [System.IO.Directory]::Delete($base, $false) }
    Assert-True (-not (Test-Path -LiteralPath $fixture)) 'All owned fixture files were removed'
}
