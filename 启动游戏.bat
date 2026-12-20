@echo off
setlocal
pushd "%~dp0"
if exist ".tools\Godot\Godot_v4.8-stable_win64.exe" (
  start "" ".tools\Godot\Godot_v4.8-stable_win64.exe" --path .
  popd
  exit /b 0
)
where godot >nul 2>nul
if errorlevel 1 (
  echo Godot 4.8 was not found.
  echo Keep the .tools\Godot folder with this project, or install Godot 4.8 and add it to PATH.
  popd
  pause
  exit /b 1
)
start "" godot --path .
popd
endlocal
