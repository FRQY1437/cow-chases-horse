# One-time resume of the exact candidate whose source, native identity, compiled
# pack/music/localization/controller gates passed, and whose native render was
# re-checked after an incidental desktop focus pause. Reuse the original locked,
# backed-up, rollback-capable publication block; do not export a different pack.
$ErrorActionPreference = 'Stop'
$Proj = Split-Path -Parent $PSScriptRoot
$Root = Split-Path -Parent $Proj
$Staging = Join-Path $Proj '_package'
$BackupRoot = Join-Path $Staging '_backups'
$Name = 'yellow_title_release'
$OutDir = Join-Path $Staging $Name
$StampId = 'b20261007_002747'
$CandidateDir = Join-Path $Staging '_candidate_b20261007_002747_18828'
$CandidateExe = Join-Path $CandidateDir 'cow_chase_horse_godot.exe'
$CandidatePck = $CandidateExe
$CandidateEmbedded = $true
$ExpectedHash = '456c7f4f6096d552809f5456cd2276494bd00641059970ad2ce266d3b1c183c7'
if ((Get-FileHash -Algorithm SHA256 $CandidateExe).Hash -ne $ExpectedHash) {
    throw 'Verified title candidate changed; refuse publication'
}
$renderLog = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'title-candidate-render.log'))
if (-not $renderLog.Contains('sky=(109, 137, 158)') -or $renderLog.Contains('!!')) {
    throw 'Expected healthy native-render recheck is missing; refuse publication'
}
$colorLog = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'title-color-candidate-pack.log'))
if (-not $colorLog.Contains('TITLE_COLOR_REGRESSION: PASS (57 checks)')) {
    throw 'Actual compiled-pack title-color regression is missing; refuse publication'
}
$scriptText = [System.IO.File]::ReadAllText((Join-Path $Proj 'build_package.ps1'))
$marker = '# 只有隔离候选的源码 smoke、构建身份、PCK 内容和（默认）真实渲染全通过，'
$start = $scriptText.IndexOf($marker)
if ($start -lt 0) { throw 'Original publication block not found' }
$publication = [ScriptBlock]::Create($scriptText.Substring($start))
& $publication
