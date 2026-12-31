@echo off
setlocal
chcp 65001 >nul
set "PYTHONUTF8=1"
set "PYTHONDONTWRITEBYTECODE=1"
where py.exe >nul 2>nul
if not errorlevel 1 (
    py -3 -B "%~dp0_maintenance\space_guard.py" %*
) else (
    where python.exe >nul 2>nul
    if errorlevel 1 (
        echo Python 3 is required. Install Python 3 before using Space Guard.
        pause
        exit /b 3
    )
    python -B "%~dp0_maintenance\space_guard.py" %*
)
set "GUARD_EXIT=%ERRORLEVEL%"
if "%~1"=="" pause
exit /b %GUARD_EXIT%
