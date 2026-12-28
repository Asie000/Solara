@echo off
setlocal
cd /d "%~dp0"
set "RELEASE=%~dp0build\windows\x64\runner\Release\solara.exe"
set "DEBUG=%~dp0build\windows\x64\runner\Debug\solara.exe"

if exist "%RELEASE%" (
  start "" "%RELEASE%"
  exit /b 0
)
if exist "%DEBUG%" (
  echo Release build not found; falling back to Debug build.
  start "" "%DEBUG%"
  exit /b 0
)

echo Solara executable not found.
echo Run "flutter build windows --release" (or --debug) in this folder first.
pause
exit /b 1
