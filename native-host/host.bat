@echo off
rem DLEverything native messenger launcher.
rem Firefox runs this file (via the registry entry installed by the setup).
rem 1) Friend install: bundled Python next to the native-host folder.
rem 2) Developer install: private .venv next to this file.
rem 3) Fallback: python on PATH.
setlocal
set "HERE=%~dp0"
if exist "%HERE%..\python\python.exe" (
  "%HERE%..\python\python.exe" "%HERE%host.py"
  goto :eof
)
if exist "%HERE%.venv\Scripts\python.exe" (
  "%HERE%.venv\Scripts\python.exe" "%HERE%host.py"
  goto :eof
)
python "%HERE%host.py"
