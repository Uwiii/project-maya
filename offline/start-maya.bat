@echo off
rem Start Maya in local-only mode with a run config (see offline\README.md, step 8).
rem
rem Usage:  offline\start-maya.bat <config.json> [more maya.py arguments]
rem
rem Refuses to start when the local-only guard is not installed in .venv (offline\install_local_only.py).
rem Run one engine at a time: each takes most of the VRAM and RAM, and the port in its config.
setlocal
for %%I in ("%~dp0..") do set "SRC=%%~fI"
if "%~1"=="" (echo usage: %~nx0 config.json [maya.py arguments] & exit /b 1)
if not exist "%~f1" (echo no such config: %~f1 & exit /b 1)
set "PY=%SRC%\.venv\Scripts\python.exe"
if not exist "%PY%" (echo %SRC%\.venv is missing: see offline\README.md, step 4 & exit /b 1)
"%PY%" -c "import socket, sys; sys.exit(0 if getattr(socket, '_maya_local_only', False) else 1)" || (
  echo local-only mode is not installed in .venv: run "%PY%" offline\install_local_only.py
  exit /b 1
)
cd /d "%SRC%"
set "MAYA_UPDATE_CHECK=0"
set "MAYA_NO_OPEN=1"
"%PY%" maya.py --config %*
if errorlevel 1 pause
endlocal
