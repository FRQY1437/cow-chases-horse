<#
=====================================================================
  build_package.ps1 — 一键打包「奶牛追马」Godot 重制版
---------------------------------------------------------------------
  用法（在 godot/ 目录下）：
      powershell -ExecutionPolicy Bypass -File .\build_package.ps1
      powershell -ExecutionPolicy Bypass -File .\build_package.ps1 -Local
      powershell -ExecutionPolicy Bypass -File .\build_package.ps1 -Name my_game -SkipVerify

  参数：
      -Local       [switch] 默认把打包好的文件夹放到 Windows 桌面；
                   加 -Local 则放到本脚本同级目录 godot/_package/。
      -Name        [string] 发布文件夹名，默认 cow_chase_horse_latest（复用固定目录）。
      -SkipVerify  [switch] 仅跳过候选版的真实窗口渲染；源码 smoke、build-info、PCK 检查仍强制执行。
       -ExportOnly  [switch] 只导出候选产物到隔离目录，不验证、不替换根目录
                    exe/pck、不组装发布文件夹（对应打包菜单选项 [4]）。
  产物（桌面或 godot/_package/ 下）：
      cow_chase_horse_latest/
          ├── cow_chase_horse_godot.exe   ← 双击即玩（默认内嵌游戏资源）
          ├── windows_xinput_bridge.dll  ← 原生手柄桥
          ├── tts_bridge.ps1             ← 安全语音桥
          ├── cow_chase_horse_godot.pck   ← 仅独立 PCK 导出时存在
          └── 使用说明.txt

  依赖（项目已自带，无需下载）：
      _godot_build/_engine/Godot_v4.7.2-stable_win64_console.exe
      %APPDATA%\Godot\export_templates\4.7.2.stable\（Windows 模板）

  兼容性：Windows PowerShell 5.1 与 PowerShell 7 均可运行（脚本为 UTF-8 BOM）。
=====================================================================
#>

[CmdletBinding()]
param(
    [switch]$Local,
    [string]$Name = "",
    [switch]$SkipVerify,
    # Export the candidate build, then stop: no verification, no swapping of the
    # root exe/pck or the published folder. The user-facing 打包.bat option [4]
    # maps here; without it that option silently fell through to a full publish.
    [switch]$ExportOnly,
    # Optional thumbprint of a publicly trusted Code Signing cert in CurrentUser\My.
    [string]$CertificateThumbprint = ""
)

$ErrorActionPreference = "Stop"
$script:NativeExitCode = 0

# ---- 编码要求：本脚本必须保存为 UTF-8 BOM --------------------------
# 脚本里的中文只有靠 BOM 才能被 Windows PowerShell 5.1 正确解码。没有 BOM 时 5.1
# 会按 ANSI 解码，中文变乱码并让字符串/数组语法崩掉，报出的是
# 「数组索引表达式丢失或无效」这类完全看不出根因的错误。这个坑真实发生过两次。
#
# 关键点：这个失败发生在**解析阶段**，早于本文件的第一行代码，所以脚本**无法**
# 自我修复 —— 任何写在这里的“自愈”代码都是不可达的（曾经确实这么写过，已删除）。
#
# 真正的兜底在 build.cmd：它先用另一个进程补回 BOM，再启动本脚本，因此任何编辑器
# 误删 BOM 都不会再让构建失败。请始终通过 `build.cmd` 触发打包：
#     build.cmd -Local
# 如果直接调用本 .ps1 而看到「数组索引表达式丢失或无效」，说明 BOM 又丢了。

# ---- 调用原生命令的封装 -------------------------------------------
# Godot 无头模式会把「editor_settings 保存失败」「证书存储读取失败」等无害
# 警告写到 stderr。Windows PowerShell 5.1 在 $ErrorActionPreference="Stop"
# 时会把原生 stderr 转成终止错误，误杀脚本。因此这里临时改为 Continue，
# 合并 stdout/stderr 返回，只以 $script:NativeExitCode 判断成败。
function Invoke-Native {
    param(
        [string]$FilePath,
        [string[]]$Arguments
    )
    $old = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $merged = & $FilePath @Arguments 2>&1
    $script:NativeExitCode = $LASTEXITCODE
    $ErrorActionPreference = $old
    return $merged
}

# Bounded space maintenance is a separate Python supervisor. These adapters are
# deliberately independent of export/publish so isolated fixtures can test them.
function Invoke-SpaceGuard {
    param(
        [string]$PythonCommand,
        [string]$SupervisorPath,
        [ValidateSet('pre-build', 'post-build')][string]$Phase,
        [string]$OutputDirectory = '',
        [string[]]$ProtectPath = @(),
        [string]$LogPath = ''
    )
    if (-not (Test-Path -LiteralPath $SupervisorPath -PathType Leaf)) {
        throw "Missing space maintenance supervisor: $SupervisorPath"
    }
    $arguments = @()
    if ($PythonCommand -eq 'py') { $arguments += '-3' }
    $arguments += @('-B', $SupervisorPath, 'auto', '--phase', $Phase)
    if ($Phase -eq 'pre-build') { $arguments += @('--reserve-gib', '1.5') }
    if ($OutputDirectory) { $arguments += @('--output-dir', $OutputDirectory) }
    foreach ($path in $ProtectPath) { $arguments += @('--protect-path', $path) }
    $output = @(Invoke-Native $PythonCommand $arguments)
    $exitCode = $script:NativeExitCode
    if ($LogPath) { $output | Out-File -LiteralPath $LogPath -Encoding UTF8 }
    $output | ForEach-Object { Write-Host $_ }
    return $exitCode
}
function Get-SpaceGuardRetentionPolicy {
    param([string]$PolicyPath)
    # Python pre-build already validates the WHOLE policy. Recheck the small
    # retention contract on this fresh read, never cast strings/bools/floats into
    # destructive settings (or trust a changed file between the two readers).
    if (-not (Test-Path -LiteralPath $PolicyPath -PathType Leaf)) { throw "Missing space policy: $PolicyPath" }
    $file = Get-Item -LiteralPath $PolicyPath -Force
    if (($file.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or $file.Length -gt 65536) {
        throw 'Space policy must be a small regular JSON file'
    }
    $policy = Get-Content -LiteralPath $PolicyPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (($policy.schema_version -isnot [int] -and $policy.schema_version -isnot [long]) -or $policy.schema_version -ne 1) {
        throw 'Space policy schema_version must be integer 1'
    }
    $settings = @{}
    foreach ($entry in @(
        @{ Key = 'backups'; Parameter = 'KeepBackups'; Min = 1; Max = 10 },
        @{ Key = 'releases'; Parameter = 'KeepReleases'; Min = 1; Max = 10 },
        @{ Key = 'previous'; Parameter = 'KeepPrevious'; Min = 1; Max = 10 },
        @{ Key = 'stale_hours'; Parameter = 'StaleHours'; Min = 24; Max = 8760 }
    )) {
        $value = $policy.retention.($entry.Key)
        if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt $entry.Min -or $value -gt $entry.Max) {
            throw "Invalid integer retention setting: $($entry.Key)"
        }
        $settings[$entry.Parameter] = [int]$value
    }
    return $settings
}
function Invoke-SpaceGuardPostBuild {
    param([string]$PythonCommand, [string]$SupervisorPath, [string]$OutputDirectory = '', [string[]]$ProtectPath, [string]$LogPath = '')
    # Publication already succeeded and the exclusive lock has been released.
    # Optional post maintenance may neither roll back nor change success status.
    try {
        $code = Invoke-SpaceGuard -PythonCommand $PythonCommand -SupervisorPath $SupervisorPath `
            -Phase 'post-build' -OutputDirectory $OutputDirectory -ProtectPath $ProtectPath -LogPath $LogPath
        if ($code -ne 0) { Write-Warning "[空间维护] 发布成功，后置维护未完成（exit $code）。" -WarningAction Continue }
    } catch {
        Write-Warning "[空间维护] 发布成功，后置维护未完成：$($_.Exception.Message)" -WarningAction Continue
    }
}

# A standalone PCK is optional: the current export preset embeds it in the EXE.
# Validate both footer and pack header instead of trusting the filename alone.
function Test-EmbeddedPack {
    param([string]$Path)
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        if ($stream.Length -lt 16) { return $false }
        $null = $stream.Seek(-12, [System.IO.SeekOrigin]::End)
        $footer = New-Object byte[] 12
        if ($stream.Read($footer, 0, 12) -ne 12) { return $false }
        if ([System.Text.Encoding]::ASCII.GetString($footer, 8, 4) -ne 'GDPC') { return $false }
        $packSize = [BitConverter]::ToUInt64($footer, 0)
        if ($packSize -lt 4 -or $packSize -ge ($stream.Length - 12)) { return $false }
        $packStart = $stream.Length - 12 - [long]$packSize
        $null = $stream.Seek($packStart, [System.IO.SeekOrigin]::Begin)
        $header = New-Object byte[] 4
        if ($stream.Read($header, 0, 4) -ne 4) { return $false }
        return [System.Text.Encoding]::ASCII.GetString($header) -eq 'GDPC'
    } finally {
        $stream.Dispose()
    }
}

# ---- 路径定位 ------------------------------------------------------
$Proj = Split-Path -Parent $MyInvocation.MyCommand.Path   # 工程目录 = 脚本所在目录
$Root = Split-Path -Parent $Proj                          # 项目根（含 _godot_build）
$Engine = Join-Path $Root "_godot_build\_engine\Godot_v4.7.2-stable_win64_console.exe"
$VerifyTool = Join-Path $Root "_godot_build\_tools\verify_export.py"
$Staging = Join-Path $Proj "_package"
$LogDir = Join-Path $Staging "_logs"
$BackupRoot = Join-Path $Staging "_backups"
$QuickTests = Join-Path $Proj "_verification\run_tests.py"
$BuildInfoVerifier = Join-Path $Proj "_verification\verify_build_info.py"
$PackVerifier = Join-Path $Proj "_verification\verify_pack.py"
$ControllerMenuVerifier = Join-Path $Proj "_verification\verify_controller_menu_pack.py"
$ArtifactRetention = Join-Path $Proj "_verification\build_artifact_retention.ps1"
$SpaceGuard = Join-Path $Root '_maintenance\space_guard.py'
$SpaceGuardPolicy = Join-Path $Root '_maintenance\space_guard_policy.json'
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
# Godot writes project.binary through OS.get_temp_dir() during export. Keep that
# scratch file inside this build's writable staging area, not the shared user TEMP.
$ExportTemp = Join-Path $Staging "_export_tmp"
New-Item -ItemType Directory -Path $ExportTemp -Force | Out-Null
$env:TEMP = $ExportTemp
$env:TMP = $ExportTemp

if ($Name -eq "") {
    $Name = "cow_chase_horse_latest"
}
if ($Local) {
    $OutDir = Join-Path $Staging $Name
} else {
    $OutDir = Join-Path ([Environment]::GetFolderPath("Desktop")) $Name
}

# ---- 前置检查 ------------------------------------------------------
if (-not (Test-Path $Engine)) {
    Write-Host "[错误] 找不到 Godot 引擎：$Engine" -ForegroundColor Red
    exit 1
}
$tpl = Join-Path $env:APPDATA "Godot\export_templates\4.7.2.stable"
if (-not (Test-Path $tpl)) {
    Write-Host "[错误] 未安装 Windows 导出模板：$tpl" -ForegroundColor Red
    Write-Host "        请先运行 _godot_build\_tools\get_templates.py 下载安装。" -ForegroundColor Yellow
    exit 1
}

Write-Host ""
Write-Host "======================================================" -ForegroundColor Cyan
Write-Host "  奶牛追马 Godot 重制版 —— 一键打包" -ForegroundColor Cyan
Write-Host "======================================================" -ForegroundColor Cyan
Write-Host "  工程目录 : $Proj"
Write-Host "  输出目录 : $OutDir"
Write-Host ""

# ---- 0. 快速源码门禁 ------------------------------------------------
# 每次导出前只跑有边界的启动/状态 smoke，不在打包器里偷偷跑全矩阵。
# 完整 spawn/fairness/sweep 套件通过 run_tests.py --suite full 显式执行。
$pyCmd = $null
if (Get-Command py -ErrorAction SilentlyContinue) {
    $probe = Invoke-Native "py" @('-3', '--version')
    if ($script:NativeExitCode -eq 0) { $pyCmd = "py" }
}
if (-not $pyCmd -and (Get-Command python -ErrorAction SilentlyContinue)) {
    $probe = Invoke-Native "python" @('--version')
    if ($script:NativeExitCode -eq 0) { $pyCmd = "python" }
}
if (-not $pyCmd) {
    Write-Host "[错误] 快速验证需要 Python 3；没有可用解释器，不发布未验证构建。" -ForegroundColor Red
    exit 1
}
# Maintenance must pass before smoke tests, build-stamp writes or any export.
# Missing/invalid protection is a hard failure; existing releases stay untouched.
try {
    $spaceGuardExit = Invoke-SpaceGuard -PythonCommand $pyCmd -SupervisorPath $SpaceGuard `
        -Phase 'pre-build' -OutputDirectory $OutDir -LogPath (Join-Path $LogDir 'space-guard-pre-build.log')
    if ($spaceGuardExit -ne 0) {
        Write-Host "[错误] 空间维护/配额检查未通过（exit $spaceGuardExit），取消构建；旧发布物未动。" -ForegroundColor Red
        exit $spaceGuardExit
    }
    $RetentionSettings = Get-SpaceGuardRetentionPolicy -PolicyPath $SpaceGuardPolicy
} catch {
    Write-Host "[错误] 空间维护保护不可用，取消构建；旧发布物未动：$($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
if (-not (Test-Path $QuickTests)) {
    Write-Host "[错误] 找不到快速测试入口：$QuickTests" -ForegroundColor Red
    exit 1
}
$quickLog = Join-Path $LogDir "quick-tests.log"
$quickOut = Invoke-Native $pyCmd @($QuickTests, '--suite', 'quick')
$quickOut | Out-File -FilePath $quickLog -Encoding UTF8
$quickOut | ForEach-Object { Write-Host $_ }
if ($script:NativeExitCode -ne 0) {
    Write-Host "[错误] 快速源码验证失败，取消导出。日志：$quickLog" -ForegroundColor Red
    exit 1
}

# ---- 1. 写入构建戳 --------------------------------------------------
# 同一个工程目录里曾经并存两套产物：根目录的 exe/pck 是旧模板版，
# 15 模块版只在 _package/module_spawn/ 下。标题页现在显示 BuildInfo 读到的
# 构建号与生成机制版本，而这个戳就是它的来源 —— 它被打进 pck，所以
# “跑的是哪一套” 是可核对的，而不是靠源码里的常量猜。
# 写成「脚本」而不是文本文件：文本文件不保证被打包，脚本一定会跟着 pck 出去。
# BuildInfo 读的就是它，所以标题页显示的正是真正在跑的那一套。
$StampId = "b{0:yyyyMMdd_HHmmss}" -f (Get-Date)
$StampTime = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
$StampPath = Join-Path (Join-Path $Proj "scripts") "build_stamp.gd"
$stamp = @(
    'class_name BuildStamp'
    'extends RefCounted'
    '## 构建戳（自动生成，请勿手工编辑）。'
    '## 用脚本而不是文本文件：文本文件不保证被打进 pck，脚本一定会。'
    ''
    "const BUILD_ID := `"$StampId`""
    "const BUILD_TIME := `"$StampTime`""
    "const SPAWN_VERSION := `"modules-15.r13`""
)
[System.IO.File]::WriteAllText($StampPath, ($stamp -join "`n") + "`n",
    (New-Object System.Text.UTF8Encoding($false)))
Write-Host "[1/4] 写入构建戳 $StampId -> scripts/build_stamp.gd" -ForegroundColor Green
$CandidateDir = Join-Path $Staging ("_candidate_{0}_{1}" -f $StampId, $PID)
if (Test-Path $CandidateDir) { Remove-Item -Recurse -Force $CandidateDir }
New-Item -ItemType Directory -Path $CandidateDir -Force | Out-Null
$CandidateExe = Join-Path $CandidateDir "cow_chase_horse_godot.exe"
$CandidatePck = Join-Path $CandidateDir "cow_chase_horse_godot.pck"

# ---- 2. 重新导入资源 ----------------------------------------------
Write-Host "[2/4] 重新导入工程资源 ..." -ForegroundColor Green
$impLog = Join-Path $LogDir "import.log"
$impOut = Invoke-Native $Engine @('--headless', '--path', $Proj, '--import')
$impOut | Out-File -FilePath $impLog -Encoding UTF8
if ($script:NativeExitCode -ne 0) {
    Write-Host "[错误] 资源导入失败（exit $script:NativeExitCode），日志：$impLog" -ForegroundColor Red
    exit 1
}

# ---- 3. 导出候选产物到隔离目录（不覆盖现有发布文件） -------------------
Write-Host "[3/4] 导出 Windows 候选版 ..." -ForegroundColor Green
$expLog = Join-Path $LogDir "export.log"
$expOut = Invoke-Native $Engine @('--headless', '--path', $Proj, '--export-release', 'Windows Desktop', $CandidateExe)
$expOut | Out-File -FilePath $expLog -Encoding UTF8
$fatalExportError = $expOut -match "GDScript Parse Error|SCRIPT ERROR|Failed to load script|Couldn't save project\.binary|Can't open file from path.*tmpproject\.binary|Corrupted header in binary project\.binary"
if ($script:NativeExitCode -ne 0 -or -not (Test-Path $CandidateExe) -or $fatalExportError) {
    Write-Host "[错误] 导出失败（exit $script:NativeExitCode），日志：$expLog" -ForegroundColor Red
    exit 1
}
$CandidateEmbedded = $false
if (-not (Test-Path $CandidatePck)) {
    if (Test-EmbeddedPack $CandidateExe) {
        $CandidatePck = $CandidateExe
        $CandidateEmbedded = $true
        Write-Host "[资源] 游戏资源已内嵌 EXE；直接验证该 EXE 的编译包。" -ForegroundColor Green
    } else {
        Write-Host "[错误] 导出后既无独立 PCK，也无有效的 EXE 内嵌 GDPC 包。" -ForegroundColor Red
        exit 1
    }
}

# ---- 3b. -ExportOnly：只导出，到此为止 --------------------------------
# 菜单里的「只导出，不组装发布文件夹」落在这里：候选产物留在隔离目录，
# 既不做验证，也不替换根目录 exe/pck 或发布文件夹。缺少这个出口时，该
# 选项会静默退化成一次完整发布（默认值），与菜单承诺不符。
if ($ExportOnly) {
    Write-Host ""
    Write-Host "[只导出] 候选产物已生成，未验证、未发布：" -ForegroundColor Yellow
    Write-Host "          $CandidateExe" -ForegroundColor Yellow
    if (-not $CandidateEmbedded) {
        Write-Host "          $CandidatePck" -ForegroundColor Yellow
    }
    Write-Host "[只导出] 未触碰根目录发布文件与发布文件夹。" -ForegroundColor Yellow
    exit 0
}

# ---- 可选：用可信发布者证书签名 --------------------------------------
# SmartScreen 对未签名、信誉不足的 EXE 会提示风险。签名证书须来自受信任 CA；
# 自签证书或仅在开发机本地信任的证书不会替玩家消除该提示。
if (-not [string]::IsNullOrWhiteSpace($CertificateThumbprint)) {
    $thumb = ($CertificateThumbprint -replace '\s', '').ToUpperInvariant()
    $cert = Get-ChildItem Cert:\CurrentUser\My | Where-Object {
        $_.Thumbprint -eq $thumb
    } | Select-Object -First 1
    if (-not $cert -or -not $cert.HasPrivateKey -or $cert.NotAfter -le (Get-Date)) {
        Write-Host "[错误] 找不到有效且含私钥的 CurrentUser\My 证书：$thumb" -ForegroundColor Red
        exit 1
    }
    $eku = @($cert.EnhancedKeyUsageList | ForEach-Object { $_.ObjectId.Value })
    if ($eku.Count -gt 0 -and $eku -notcontains '1.3.6.1.5.5.7.3.3') {
        Write-Host "[错误] 证书不包含 Code Signing 用途 (1.3.6.1.5.5.7.3.3)。" -ForegroundColor Red
        exit 1
    }
    $signTool = (Get-Command signtool.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $signTool) {
        $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
        if (Test-Path $kits) {
            $signTool = Get-ChildItem $kits -Directory | Sort-Object Name -Descending |
                ForEach-Object { Join-Path $_.FullName 'x64\signtool.exe' } |
                Where-Object { Test-Path $_ } | Select-Object -First 1
        }
    }
    if (-not $signTool) {
        Write-Host "[错误] 找不到 Windows SDK signtool.exe，无法签署候选程序。" -ForegroundColor Red
        exit 1
    }
    Write-Host "[签名] 使用证书 $($cert.Subject) 对候选 exe 签名 ..." -ForegroundColor Green
    $signLog = Join-Path $LogDir 'codesign.log'
    $signOut = Invoke-Native $signTool @('sign', '/v', '/sha1', $thumb, '/fd', 'SHA256',
        '/tr', 'https://timestamp.digicert.com', '/td', 'SHA256', $CandidateExe)
    $signOut | Out-File -FilePath $signLog -Encoding UTF8
    $signOut | ForEach-Object { Write-Host $_ }
    $signature = Get-AuthenticodeSignature $CandidateExe
    if ($script:NativeExitCode -ne 0 -or $signature.Status -ne 'Valid') {
        Write-Host "[错误] EXE 签名或签名验证失败；旧发布物未触碰。日志：$signLog" -ForegroundColor Red
        exit 1
    }
}

# ---- 4. 验证候选包（失败绝不碰现有发布物） ---------------------------
Write-Host "[4/4] 验证隔离候选版 ..." -ForegroundColor Green
foreach ($requiredTool in @($BuildInfoVerifier, $PackVerifier, $ControllerMenuVerifier)) {
    if (-not (Test-Path $requiredTool)) {
        Write-Host "[错误] 缺少发布验证器：$requiredTool" -ForegroundColor Red
        exit 1
    }
}
$buildInfoLog = Join-Path $LogDir "candidate-build-info.log"
$buildInfoOut = Invoke-Native $pyCmd @($BuildInfoVerifier, '--exe', $CandidateExe, '--out-dir', $CandidateDir)
$buildInfoOut | Out-File -FilePath $buildInfoLog -Encoding UTF8
$buildInfoOut | ForEach-Object { Write-Host $_ }
if ($script:NativeExitCode -ne 0) {
    Write-Host "[错误] 候选 exe 构建身份检查失败；旧发布物未触碰。日志：$buildInfoLog" -ForegroundColor Red
    exit 1
}

$packLog = Join-Path $LogDir "candidate-pck.log"
$packOut = Invoke-Native $pyCmd @($PackVerifier, '--pck', $CandidatePck, '--engine', $Engine, '--log', (Join-Path $CandidateDir 'pck-content.log'))
$packOut | Out-File -FilePath $packLog -Encoding UTF8
$packOut | ForEach-Object { Write-Host $_ }
if ($script:NativeExitCode -ne 0) {
    Write-Host "[错误] 候选 PCK 内容检查失败；旧发布物未触碰。日志：$packLog" -ForegroundColor Red
    exit 1
}

# Check the candidate's compiled pack UI with real controller events, paired
# with native executable build identity (release templates forbid --main-pack).
# --pck is the EXE itself for embedded exports; no adjacent PCK is required.
# This prevents shipping an old mouse-only menu despite passing source tests.
$controllerMenuLog = Join-Path $LogDir "candidate-controller-menu.log"
$controllerMenuOut = Invoke-Native $pyCmd @($ControllerMenuVerifier, '--pck', $CandidatePck, '--exe', $CandidateExe,
    '--log', (Join-Path $CandidateDir 'controller-menu-pack.log'), '--out-dir', $CandidateDir)
$controllerMenuOut | Out-File -FilePath $controllerMenuLog -Encoding UTF8
$controllerMenuOut | ForEach-Object { Write-Host $_ }
if ($script:NativeExitCode -ne 0) {
    Write-Host "[错误] 候选程序的手柄菜单/设置验证失败；旧发布物未触碰。日志：$controllerMenuLog" -ForegroundColor Red
    exit 1
}

if (-not $SkipVerify) {
    if (-not (Test-Path $VerifyTool)) {
        Write-Host "[错误] 缺少真实渲染验证器：$VerifyTool" -ForegroundColor Red
        exit 1
    }
    Write-Host "[验证] 对候选程序（内嵌或独立资源包）做真实窗口渲染检查 ..." -ForegroundColor Green
    $vLog = Join-Path $LogDir "candidate-render.log"
    $vOut = Invoke-Native $pyCmd @($VerifyTool, '--exe', $CandidateExe, '--out-dir', $CandidateDir, '--at', '5')
    $vOut | Out-File -FilePath $vLog -Encoding UTF8
    $vOut | ForEach-Object { Write-Host $_ }
    if ($script:NativeExitCode -ne 0) {
        Write-Host "[错误] 候选窗口渲染失败；旧发布物未触碰。日志：$vLog" -ForegroundColor Red
        exit 1
    }
}

# 只有隔离候选的源码 smoke、构建身份、PCK 内容和（默认）真实渲染全通过，
# 才准备两个待发布副本；最终替换失败会尽力回滚到原 exe+pck/发布目录。
#
# 并发构建必须串行化：多个 build_package.ps1 同时跑时，它们各自暂存正确的
# 候选，却会先后替换同一个根目录 exe+pck，后完成的那个静默胜出——曾导致根目录
# 一度是另一次构建的产物。用一个独占锁把「替换根目录/发布目录」这一段保护起来。
$LockPath = Join-Path $Proj ".build_package.lock"
$LockStream = $null
$LockWaitSeconds = 600
$LockDeadline = (Get-Date).AddSeconds($LockWaitSeconds)
while ($true) {
    try {
        $LockStream = [System.IO.File]::Open($LockPath, [System.IO.FileMode]::OpenOrCreate,
            [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        break
    } catch [System.IO.IOException] {
        if ((Get-Date) -ge $LockDeadline) {
            Write-Host "[错误] 等待其他构建释放发布锁超时：$LockPath" -ForegroundColor Red
            exit 1
        }
        Write-Host "[*] 另一次构建正在发布（$LockPath），等待中 ..." -ForegroundColor DarkGray
        Start-Sleep -Milliseconds 750
    }
}
$LockStream.SetLength(0)
$LockBytes = [System.Text.Encoding]::UTF8.GetBytes("$StampId pid=$PID at=$(Get-Date -Format o)")
$LockStream.Write($LockBytes, 0, $LockBytes.Length)
$LockStream.Flush()
$OutParent = Split-Path -Parent $OutDir
New-Item -ItemType Directory -Path $OutParent -Force | Out-Null
$Tag = "{0}_{1}" -f $StampId, $PID
$RootStage = Join-Path $Staging ("_root_stage_{0}" -f $Tag)
$PublishStage = Join-Path $OutParent ("._{0}_stage_{1}" -f $Name, $Tag)
$RootExe = Join-Path $Proj "cow_chase_horse_godot.exe"
$RootPck = Join-Path $Proj "cow_chase_horse_godot.pck"
$RootDll = Join-Path $Proj "windows_xinput_bridge.dll"
$RootBackup = Join-Path $BackupRoot $Tag
$PublishBackup = "$OutDir.previous.$Tag"
if (Test-Path $RootBackup) {
    Write-Host "[错误] 备份目标已存在，拒绝覆盖：$RootBackup" -ForegroundColor Red
    exit 1
}
if (Test-Path $PublishBackup) {
    Write-Host "[错误] 发布回滚目录已存在，拒绝覆盖：$PublishBackup" -ForegroundColor Red
    exit 1
}
foreach ($dir in @($RootStage, $PublishStage)) {
    if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}
New-Item -ItemType Directory -Path $RootBackup -Force | Out-Null
# A GDExtension dependency must be a real file on disk, so the native XInput
# bridge ships beside the EXE instead of inside its embedded or standalone PCK.
$NativeBridge = Join-Path $Proj "native\windows_xinput_bridge.dll"
if (-not (Test-Path $NativeBridge)) {
    Write-Host "[错误] 缺少原生手柄模块：$NativeBridge" -ForegroundColor Red
    exit 1
}
# Preserve the known-working on-disk speech bridge, with a source fallback for
# a clean checkout. It remains a real file next to the published executable.
$SpeechBridge = Join-Path $Proj 'tts_bridge.ps1'
if (-not (Test-Path $SpeechBridge)) { $SpeechBridge = Join-Path $Proj 'native\tts_bridge.ps1' }
if (-not (Test-Path $SpeechBridge)) {
    Write-Host "[错误] 缺少安全语音桥：$SpeechBridge" -ForegroundColor Red
    exit 1
}
Copy-Item $NativeBridge $RootStage
Copy-Item $NativeBridge $PublishStage
Copy-Item $SpeechBridge $PublishStage
Copy-Item $CandidateExe $RootStage
Copy-Item $CandidateExe $PublishStage
if (-not $CandidateEmbedded) {
    Copy-Item $CandidatePck $RootStage
    Copy-Item $CandidatePck $PublishStage
}

$PackageUsage = if ($CandidateEmbedded) {
    '  游戏资源已内嵌 cow_chase_horse_godot.exe，无需单独的 .pck；请保留同目录手柄 DLL 和 tts_bridge.ps1。'
} else {
    '  exe 与同目录 cow_chase_horse_godot.pck 必须配套使用；请同时保留手柄 DLL 和 tts_bridge.ps1。'
}
$readme = @(
    "奶牛追马 (Cow Chases Horse) — Godot 重制版"
    "Build: $StampId / modules-15.r13"
    "构建时间：$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    ""
    "【如何游玩】"
    "  双击 cow_chase_horse_godot.exe 即可开始。"
    $PackageUsage
    ""
    "【模式】"
    "  点击开始游戏先选择无尽模式或挑战模式；也可在选择卡按 1 / 2。"
    "  选中挑战模式后进入第二层难度选择：休闲模式（默认解锁）/ 硬核模式。"
    "  硬核模式初始锁定，完整通关一次休闲模式后解锁；锁定状态显示锁图标和提示，不能进入。"
    "  解锁状态保存在存档里，重启游戏后依然有效；重置进度会一并清除。"
    "  休闲模式沿用原有挑战规则；硬核模式固定只有一颗心，受到一次有效伤害立即结束，且不能靠回血绕过。"
    "  两模式下蹲上限 1.5 秒。休闲挑战初始 3 心，每 1000 米 +1 心（最多 5 心），2000 米迎战诺米。"
    "  挑战心数显示为左下角逐颗红心，多少心就多少颗；无尽不显示。硬核恒为一颗。"
    "  挑战中跳过后方奶牛，让它撞中诺米；心数耗尽失败，击飞诺米胜利。"
    ""
    "【死亡动画：诺米救援】"
    "  挑战模式的失败与胜利共用同一段完整救援剧情，动画期间停止操作与伤害判定，动画结束后才显示结算。"
    "  剧情依次为：奶牛从右侧冲进画面撞飞诺米 → 诺米翻转飞出并摔在路面弹一下 → 四名救援人员抬担架赶来、"
    "  救护车同时倒车入场 → 把诺米抬上担架 → 合力抬向救护车并送进车厢 → 救护车闪灯驶离。"
    "  全程连贯、无血腥画面，总时长约 7 秒，顶部字幕按阶段提示。"
    ""
    "【诺米战】"
    "  诺米战是编排好的连招节奏战，不是音游：没有准度判定、踩点惩罚或音乐评分，静音也能玩。"
    "  攻击按固定乐句出招（如两次短促羽毛→停顿→伸头重击→收招），一招一式有起手、停顿和收招。"
    "  一组羽毛只用一个高度：上路羽毛只能地面下蹲躲，下路羽毛只能跳；同一句里不会同时逼你跳又逼你蹲。"
    "  每个乐句的最后一招是重音：起手更长（预告更久、绝不更早到）、扇翅更大、有一次短音效和轻微震动。"
    "  三个阶段逐步递进：先分别教跳和蹲，再把招式组合起来，最后变长、变组合并加入蓄力长短变化。"
    "  伸头蓄力时鹅头由白渐变到红作为预警；俯冲有橙红预警虚线；上路俯冲只能地面下蹲躲。"
    "  休息牛至少预警 1.5 秒；每次休息仍只有一只，跳过它让牛撞鹅才算反击成功。"
    "  原跳跃物理、1.5 秒下蹲上限、真实碰撞扣心与九次牛撞鹅通关条件全部保留。"
    ""
    "【手柄操作】"
    "  十字键或左摇杆上下选择开始游戏/设置/退出；A（PS×）确认，B（PS○）返回。"
    "  设置中上下选择项目，左右调整当前项（音量、下拉选项、复选框）；A开下拉框并确认，B关本层。"
    "  标题/模式/暂停等竖排菜单只用上下移动，左右不会跳行；模式卡用左右切换无尽/挑战。"
    "  暂停界面再按一次 X（PS□）或 Menu（Options）即可取消暂停，B 也返回游戏。"
    "  默认黄色焦点在开始游戏；焦点框只在导航时短暂显示，停止操作后淡出，鼠标操作立即隐藏。"
    ""
    "【手柄游玩】"
    "  A（PS×）跳跃；LT（L2）按住下蹲，B（PS○）或十字键↓备选；X（PS□）或 Menu（Options）暂停/继续。"
    "  跑道和Boss战中X与B都只暂停或下蹲，不返回；左摇杆不移动跑道马。暂停重开需要确认。"
    "  结算：十字键/左摇杆左右选按钮，A同模式再来，B标题，X（PS□）模式选择。"
    "  星球：左摇杆移动，A跳跃，X互动，B退出确认。"
    "  任天堂布局（Switch/Joy-Con/Pro）自动适配：按手柄上印的 A 即确认、印的 B 即返回，提示字母同步。"
    "  若系统手柄正常而 Godot 自身枚举不到设备，会自动启用同目录 windows_xinput_bridge.dll 读取 Xbox 手柄；"
    "  缺少该文件时键盘鼠标与原有玩法不受影响。"
    ""
    "【键盘操作】"
    "  跳跃    空格 / 上 / W"
    "  下蹲    下 / S（最多 1.5 秒自动起身；松开再按才能重新下蹲）"
    "  暂停    P"
    "  重开    R（暂停中需要确认）"
    "  暂停/返回  ESC（游戏中暂停、结算回标题）"
    "  无敌开关  ↑ ↓ ← → B A（再输入一次关闭）"
    "  Boss 快捷  挑战跑道中依次按 B O S S（也兼容 B O O S），跳至 1900 米。重复字母要松开再按。"
    "  点击游戏窗口后输入，大小写均可；暂停时先按 P 恢复。不在无尽/死亡/战斗中生效。"
    ""
    "【设置 / 语言】"
    "  标题页与暂停菜单可调主音量、全屏分辨率，并开关失去窗口焦点时自动暂停。"
    "  设置页可滚动；鼠标滚轮浏览，手柄上下导航会自动滚动到当前项目。"
    "  在设置 / 语言选择简体中文、English、日本語、Español、Русский、한국어（中英日西俄韩）。"
    "  语言即时切换并自动记忆，下次启动恢复；暂停中切换语言不会重开或改变游戏进度。"
    "  自动暂停后切回游戏，按 P 继续。"
    ""
    "【说明】"
    "  界面字体沿用自带 Noto Sans CJK，并统一加了字重，还原多语言版之前的粗细观感。"
    "  高位羽毛中心与马头参考线对齐（y380），只能下蹲躲避，跳跃不能越过；低位羽毛仍需跳跃。"
    "  飞牛有自己略低的飞行线（整体下调 25px），扇翼动画保持腿部高度固定。飞牛预警暂缓新追击牛，已有追击牛继续。"
    "  挑战模式撞到仙人掌/追击牛/飞牛时，障碍不会消失：扣 1 心后在 1.2 秒无敌帧内直接穿过去，障碍继续走完自己的行程。"
    "  无尽模式不变，首次接触即死。"
    "  挑战模式 BGM 在 1800 米开始逐渐变轻，1900 米完全停下并转成狂风呼啸声；撞醒大鹅、大鹅大喊一声之后才开始播 Boss 战 BGM。"
    "  1900 米只是不再生成新的仙人掌/飞牛，已经在路上的障碍会继续走完，不会凭空消失；2000 米进竞技场才清场。"
    "  暂停时音乐完全停止（不是变小），接近段的风声也一起停；恢复后从原位置继续。"
    "  主菜单/难度选择/暂停菜单/设置/无障碍全部支持键盘：方向键移动，空格确定；设置里左右调滑条、空格切开关。"
    "  伪人掌只在无尽模式出现，概率 10%；挑战模式不生成伪人掌，全部是真实仙人掌。"
    "  普通追击牛在首次速度提升后出现并只追逐一轮；每局有约 1/3 概率出现飞牛，每局最多一只。"
    "  飞升包含马头替换与马腿螺旋桨动画，伪人掌星球有伪人掌仙人。"
    "  最高分保存在系统 user:// 目录；音量即时保存在 user://，并在游戏目录写一份备用音量设置。"
) -join [Environment]::NewLine
$readme | Out-File -FilePath (Join-Path $PublishStage "使用说明.txt") -Encoding UTF8
# Explicit ownership also recognizes future custom -Name releases. A marker is
# never sufficient to delete source/config/save data or a linked directory.
$artifactMarker = [ordered]@{
    schemaVersion = 1
    managedBy = 'cow_chase_horse.build_package'
    kind = 'release'
    tag = $Tag
    publishedUtc = [datetime]::UtcNow.ToString('o')
}
$artifactMarker | ConvertTo-Json | Out-File -LiteralPath (Join-Path $PublishStage '.build-artifact.json') -Encoding UTF8

$oldRootExeMoved = $false
$oldRootPckMoved = $false
$oldRootDllMoved = $false
$oldPublishMoved = $false
$newRootExeMoved = $false
$newRootPckMoved = $false
$newRootDllMoved = $false
$newPublishMoved = $false
try {
    if (Test-Path $RootExe) { Move-Item $RootExe (Join-Path $RootBackup "cow_chase_horse_godot.exe"); $oldRootExeMoved = $true }
    if (Test-Path $RootPck) { Move-Item $RootPck (Join-Path $RootBackup "cow_chase_horse_godot.pck"); $oldRootPckMoved = $true }
    if (Test-Path $RootDll) { Move-Item $RootDll (Join-Path $RootBackup "windows_xinput_bridge.dll"); $oldRootDllMoved = $true }
    Move-Item (Join-Path $RootStage "cow_chase_horse_godot.exe") $RootExe
    $newRootExeMoved = $true
    if (-not $CandidateEmbedded) {
        Move-Item (Join-Path $RootStage "cow_chase_horse_godot.pck") $RootPck
        $newRootPckMoved = $true
    }
    Move-Item (Join-Path $RootStage "windows_xinput_bridge.dll") $RootDll
    $newRootDllMoved = $true

    if (Test-Path $OutDir) {
        Move-Item $OutDir $PublishBackup
        $oldPublishMoved = $true
    }
    Move-Item $PublishStage $OutDir
    $newPublishMoved = $true
    # Retention runs only after BOTH publishes succeed, while the exclusive
    # publish lock is still held. Its own catch must not trigger rollback.
    # Only local _package artifacts are managed; desktop history is untouched.
    try {
        if (-not (Test-Path -LiteralPath $ArtifactRetention -PathType Leaf)) {
            throw "Missing artifact retention helper: $ArtifactRetention"
        }
        $retentionResults = @(& $ArtifactRetention -PackageRoot $Staging -Apply -PublishLock $LockStream `
            -ProtectPath @($OutDir, $RootBackup, $PublishBackup, $CandidateDir, $RootStage) @RetentionSettings)
        foreach ($result in $retentionResults) {
            if ($result.Action -eq 'Removed') {
                Write-Host "[保留策略] 已移除旧的本地构建目录：$($result.Path)" -ForegroundColor DarkGray
            } elseif ($result.Action -eq 'Trimmed') {
                Write-Host "[保留策略] 已移除过期候选/发布暂存的 exe/pck，存档与日志未动：$($result.Path)" -ForegroundColor DarkGray
            }
        }
    } catch {
        Write-Warning "[保留策略] 清理未完成；本次已验证发布与回滚备份保持有效：$($_.Exception.Message)" -WarningAction Continue
    }
} catch {
    if ($newPublishMoved -and (Test-Path $OutDir)) { Remove-Item -Recurse -Force $OutDir }
    if ($oldPublishMoved -and (Test-Path $PublishBackup)) { Move-Item $PublishBackup $OutDir }
    if ($newRootExeMoved -and (Test-Path $RootExe)) { Remove-Item -Force $RootExe }
    if ($newRootPckMoved -and (Test-Path $RootPck)) { Remove-Item -Force $RootPck }
    if ($newRootDllMoved -and (Test-Path $RootDll)) { Remove-Item -Force $RootDll }
    if ($oldRootDllMoved -and (Test-Path (Join-Path $RootBackup "windows_xinput_bridge.dll"))) {
        Move-Item (Join-Path $RootBackup "windows_xinput_bridge.dll") $RootDll
    }
    if ($oldRootExeMoved -and (Test-Path (Join-Path $RootBackup "cow_chase_horse_godot.exe"))) {
        Move-Item (Join-Path $RootBackup "cow_chase_horse_godot.exe") $RootExe
    }
    if ($oldRootPckMoved -and (Test-Path (Join-Path $RootBackup "cow_chase_horse_godot.pck"))) {
        Move-Item (Join-Path $RootBackup "cow_chase_horse_godot.pck") $RootPck
    }
    throw
} finally {
    # Release the publish lock on every path, success or rollback.
    if ($LockStream -ne $null) {
        $LockStream.Dispose()
        $LockStream = $null
        Remove-Item -LiteralPath $LockPath -Force -ErrorAction SilentlyContinue
    }
}

if (Test-Path $RootStage) { Remove-Item -Recurse -Force $RootStage }
if (Test-Path $CandidateDir) { Remove-Item -Recurse -Force $CandidateDir }

# This is intentionally outside the publisher/rollback try and after live staging
# cleanup. The supervisor only manages local artifacts; Desktop history is kept.
Invoke-SpaceGuardPostBuild -PythonCommand $pyCmd -SupervisorPath $SpaceGuard -OutputDirectory $OutDir `
    -ProtectPath @($OutDir, $RootBackup, $PublishBackup, $RootExe, $RootPck) `
    -LogPath (Join-Path $LogDir 'space-guard-post-build.log')

Write-Host ""
Write-Host "已验证并发布；旧文件备份保留于：$RootBackup" -ForegroundColor Cyan
Write-Host "发布文件夹：$OutDir" -ForegroundColor Cyan
Get-ChildItem $OutDir | Format-Table Name, Length -AutoSize
Write-Host "历史发布目录（如有）：$PublishBackup" -ForegroundColor DarkGray
Write-Host "打包完成！" -ForegroundColor Green
exit 0
