@echo off
chcp 65001 >nul
title 奶牛追马 - 一键打包
echo ============================================
echo   奶牛追马 Godot 重制版 - 一键打包
echo ============================================
echo.
echo   按 [1] 打包到桌面（默认）
echo   按 [2] 打包到 godot\_package 文件夹
echo   按 [3] 打包到桌面并跳过渲染验证
echo   按 [4] 只导出，不组装发布文件夹
echo   其他任意键退出
echo.
set "CHOICE="
set /p CHOICE=请选择 (1/2/3/4，直接回车=1):

rem 直接回车时 set /p 不会赋值，CHOICE 仍为未定义（展开成空串）；某些调用方式
rem 还会塞进空白字符。菜单既然写了“[1] 是默认”，空输入/纯空白就必须等于 1，
rem 否则按“接受默认”回车会走到取消分支，什么都没打出来。
rem 顺序要紧：必须先处理“未定义”（直接回车），再去空格。对未定义变量做
rem %CHOICE: =% 替换不会得到空串，而是留下替换表达式的残骸，比较必然失败。
if not defined CHOICE set "CHOICE=1"
if defined CHOICE set "CHOICE=%CHOICE: =%"
if "%CHOICE%"=="" set "CHOICE=1"

set "FLAGS="
if "%CHOICE%"=="1" goto run
if "%CHOICE%"=="2" goto local
if "%CHOICE%"=="3" goto skipverify
if "%CHOICE%"=="4" goto exportonly
goto cancel

:local
set "FLAGS=-Local"
goto run

:skipverify
set "FLAGS=-SkipVerify"
goto run

:exportonly
set "FLAGS=-ExportOnly"
goto run

:cancel
echo.
echo 输入无效，已取消，未做任何打包。
echo.
pause
exit /b 0

:run
echo.
echo 开始打包，请稍候（约 1-2 分钟）...
echo.
call "%~dp0build.cmd" %FLAGS%
set CODE=%ERRORLEVEL%
echo.
if "%CODE%"=="0" (
    echo [OK] 打包完成，请查看上方输出中的"已生成发布文件夹"路径。
) else (
    echo [错误] 打包失败，退出码 %CODE%。请查看上方错误信息。
)
echo.
pause
