@echo off
REM =====================================================================
REM  build.cmd - launch build_package.ps1 with correct UTF-8 handling.
REM
REM  WHY THIS EXISTS. build_package.ps1 contains Chinese inside string
REM  literals, so Windows PowerShell 5.1 must decode it as UTF-8, which it
REM  only does when the file starts with a UTF-8 BOM. Without the BOM, 5.1
REM  falls back to the ANSI code page, the Chinese turns to mojibake, and
REM  the script dies with misleading parser errors such as
REM  "Array index expression is missing or not valid."
REM
REM  That failure happens at PARSE time, before any line of the script can
REM  run, so the script cannot repair itself. This launcher restores the BOM
REM  first, then runs the build, so a stripped BOM can never break the build
REM  again no matter which editor was used.
REM
REM  Usage (from the godot/ directory):
REM      build.cmd
REM      build.cmd -Local
REM      build.cmd -Local -SkipVerify
REM =====================================================================
setlocal

set "SCRIPT=%~dp0build_package.ps1"
if not exist "%SCRIPT%" (
    echo [error] build_package.ps1 not found next to build.cmd
    exit /b 1
)
set "BUILD_SCRIPT=%SCRIPT%"

REM --- restore the UTF-8 BOM if an editor stripped it -------------------
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "$p = $env:BUILD_SCRIPT; $b = [System.IO.File]::ReadAllBytes($p); if ($b.Length -lt 3 -or $b[0] -ne 0xEF -or $b[1] -ne 0xBB -or $b[2] -ne 0xBF) { $t = [System.IO.File]::ReadAllText($p, [System.Text.Encoding]::UTF8); [System.IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true))); Write-Host '[encoding] restored UTF-8 BOM on build_package.ps1' }"
if errorlevel 1 (
    echo [error] could not verify/restore script encoding
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%SCRIPT%" %*
exit /b %errorlevel%
