@echo off
setlocal EnableExtensions
rem Forever AH Tooltip - removes the automatic update tasks created by Update-Prices.cmd.
set "TASK=ForeverAHTooltip"
schtasks /Delete /TN "%TASK%" /F >nul 2>&1
schtasks /Delete /TN "%TASK% Refresh" /F >nul 2>&1
echo Automatic updates removed (or none was registered). Run Update-Prices.cmd by hand from now on.
pause
