@echo off
setlocal EnableExtensions
rem Forever AH Tooltip - downloads the latest public AH prices into Data.lua next to this script,
rem and when double-clicked also switches on automatic refresh (Windows Task Scheduler) if it is not on yet,
rem then checks GitHub Releases for a newer addon version and offers to install it.
rem Usage: Update-Prices.cmd [--silent]
rem   (no argument)  double-click mode: updates the prices and shows how old the downloaded snapshot is,
rem                  makes sure the sign-in + 30-minute refresh tasks exist (tasks that already exist are
rem                  left alone), then asks [Y/N] whether to install a newer addon version from GitHub
rem                  Releases if there is one (Data.lua is kept), then waits so the window stays readable.
rem                  /reload is only suggested when Data.lua really changed
rem   --silent       scheduled runs: only refreshes Data.lua - never touches Task Scheduler or addon code,
rem                  never contacts GitHub, no pause, exit code only (0 = updated, 1 = kept the old file)
set "URL=https://wow-forever-ah-web.pages.dev/api/market/tooltip"
set "DST=%~dp0Data.lua"
set "NEW=%~dp0Data.lua.tmp"
set "SILENT=0"
if /i "%~1"=="--silent" set "SILENT=1"
if not "%~1"=="" if "%SILENT%"=="0" (
    echo Usage: Update-Prices.cmd [--silent]
    exit /b 2
)

rem An empty Data.lua.tmp folder left behind by version 0.1.0 (its TMP variable shadowed the Windows one,
rem which made PowerShell create that folder) would block every download from here on, so remove it.
if exist "%NEW%\" rmdir /s /q "%NEW%" >nul 2>&1
del /q "%NEW%" >nul 2>&1
curl.exe -fsSL --compressed --max-time 30 -o "%NEW%" "%URL%"
if errorlevel 1 (
    echo Download failed - keeping the existing Data.lua. Check your internet connection and try again.
    goto :fail
)
rem Reject anything that is not the data chunk (an HTML error page, a truncated download, ...).
findstr /c:"ForeverAHTooltip_Data" "%NEW%" >nul
if errorlevel 1 goto :invalid
findstr /c:"items = " "%NEW%" >nul
if errorlevel 1 goto :invalid
rem Interactive mode only: note whether Data.lua really changes (a new file or different bytes), so the
rem /reload reminder below is printed only when it does. fc /b is built into Windows (no PowerShell) and
rem exits 0 for identical files. Like everything that touches the folder path this uses goto labels, never
rem parenthesized if-blocks: the path may contain parentheses (C:\Program Files (x86)\...).
set "CHANGED=1"
if "%SILENT%"=="1" goto :replace
if not exist "%DST%" goto :replace
fc /b "%DST%" "%NEW%" >nul 2>&1
if errorlevel 1 goto :replace
set "CHANGED=0"
:replace
move /y "%NEW%" "%DST%" >nul
if errorlevel 1 (
    echo Could not replace Data.lua - close World of Warcraft or check the folder permissions, then try again.
    goto :fail
)
rem Scheduled (--silent) runs end here: they only ever refresh Data.lua.
if "%SILENT%"=="1" exit /b 0

rem Interactive mode only: show how old the downloaded snapshot is (generatedAt, the collector's Unix time,
rem as a local date/time plus its age). Fail-open: without PowerShell the line is simply skipped and the
rem update still counts as done.
powershell.exe -NoProfile -Command "$ErrorActionPreference = 'Stop'; try { $t = Get-Content -Raw -LiteralPath $env:DST; $m = [regex]::Match($t, 'generatedAt\s*=\s*(\d+)'); if (-not $m.Success) { exit 0 }; $ts = [int64]$m.Groups[1].Value; if ($ts -le 0) { exit 0 }; $dto = [DateTimeOffset]::FromUnixTimeSeconds($ts); $mins = [math]::Floor(([DateTimeOffset]::UtcNow - $dto).TotalMinutes); if ($mins -lt 1) { $ago = 'just now' } elseif ($mins -lt 60) { $ago = '{0} min ago' -f $mins } elseif ($mins -lt 1440) { $ago = '{0}h ago' -f [math]::Floor($mins / 60) } else { $ago = '{0}d ago' -f [math]::Floor($mins / 1440) }; 'Price snapshot: {0:yyyy-MM-dd HH:mm} ({1})' -f $dto.LocalDateTime, $ago } catch { exit 0 }" 2>nul
rem The scheduler status lines below use these two: /reload only when Data.lua really changed.
set "STATE=Prices updated"
set "RELOAD=Type /reload in WoW to load them."
if "%CHANGED%"=="1" goto :schedule
set "STATE=Prices are already up to date"
set "RELOAD=No /reload needed."

:schedule
rem Interactive mode only: Data.lua is updated, now make sure both background refresh tasks exist.
rem A task that already exists is never recreated or changed. This part uses goto labels instead of
rem parenthesized if-blocks on purpose: the script folder path (and the RUN variable built from it)
rem may contain parentheses, e.g. under C:\Program Files (x86), which would close a block early.
set "TASK=ForeverAHTooltip"
set "RUN=wscript.exe //B \"%~dp0RunHidden.vbs\""
if not exist "%~dp0RunHidden.vbs" goto :novbs
set "MADE="
schtasks /Query /TN "%TASK%" >nul 2>&1
if not errorlevel 1 goto :chk_refresh
set "MADE=1"
schtasks /Create /TN "%TASK%" /SC ONLOGON /DELAY 0001:00 /TR "%RUN%" /F >nul
if errorlevel 1 goto :taskfail
:chk_refresh
schtasks /Query /TN "%TASK% Refresh" >nul 2>&1
if not errorlevel 1 goto :chk_done
set "MADE=1"
schtasks /Create /TN "%TASK% Refresh" /SC MINUTE /MO 30 /TR "%RUN%" /F >nul
if errorlevel 1 goto :taskfail
:chk_done
if defined MADE goto :enabled
echo %STATE% (automatic 30-minute updates are already on). %RELOAD%
goto :check_update

:enabled
echo %STATE% and automatic updates enabled (at sign-in and every 30 minutes). %RELOAD%
goto :check_update

:taskfail
echo %STATE%. %RELOAD%
echo Could not enable automatic updates automatically. Right-click Update-Prices.cmd and choose "Run as administrator" if you want them.
goto :check_update

:novbs
echo %STATE%. %RELOAD%
echo RunHidden.vbs is missing next to this script, so automatic updates cannot run. Reinstall the addon folder.
goto :check_update

:check_update
rem Interactive mode only: the prices are updated and the scheduled tasks are sorted out, so now look
rem for a newer addon version on GitHub Releases. This part is fail-open - offline, rate-limited, an
rem HTTP error or no release yet all simply mean "no update", so a successful price update never turns
rem into an error. Like :schedule it only uses goto labels, never parenthesized if-blocks: the folder
rem path may contain parentheses (C:\Program Files (x86)\...), which would close a block early.
set "TOC=%~dp0ForeverAHTooltip.toc"
set "GHAPI=https://api.github.com/repos/ACicmansky/ForeverAHTooltip/releases/latest"
set "GHZIPURL=https://github.com/ACicmansky/ForeverAHTooltip/releases/latest/download/ForeverAHTooltip.zip"
set "GHJSON=%TEMP%\ForeverAHTooltip-release.json"
set "GHINST=%TEMP%\ForeverAHTooltip-installed.txt"
set "GHLATEST=%TEMP%\ForeverAHTooltip-latest.txt"
set "GHZIP=%TEMP%\ForeverAHTooltip-update.zip"
set "GHDIR=%TEMP%\ForeverAHTooltip-unpack"
curl.exe -fsSL --max-time 8 -H "Accept: application/vnd.github+json" -o "%GHJSON%" "%GHAPI%" 2>nul
if errorlevel 1 goto :done
rem PowerShell reads both versions, keeps only the numeric core (a "v" prefix or a "-beta" suffix is
rem ignored) and exits 0 = a newer release exists, 10 = up to date, anything else = cannot tell.
powershell.exe -NoProfile -Command "$ErrorActionPreference = 'Stop'; try { $toc = Get-Content -Raw -LiteralPath $env:TOC; $json = Get-Content -Raw -LiteralPath $env:GHJSON; $mi = [regex]::Match($toc, '(?m)^##\s*Version:[ \t]*v?(\d+(?:\.\d+)+)'); $ml = [regex]::Match(([string]($json | ConvertFrom-Json).tag_name), '^\s*v?(\d+(?:\.\d+)+)'); if (-not $mi.Success -or -not $ml.Success) { exit 11 }; $i = [version]$mi.Groups[1].Value; $l = [version]$ml.Groups[1].Value; Set-Content -LiteralPath $env:GHINST -Value $mi.Groups[1].Value; if ($l -le $i) { exit 10 }; Set-Content -LiteralPath $env:GHLATEST -Value $ml.Groups[1].Value; exit 0 } catch { exit 11 }"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" if not "%RC%"=="10" goto :done
set "INSTALLED="
set /p "INSTALLED="<"%GHINST%"
if not defined INSTALLED goto :done
if "%RC%"=="10" goto :upd_current
set "LATEST="
set /p "LATEST="<"%GHLATEST%"
if not defined LATEST goto :done
rem Both versions are in memory now, so the three scratch files can go before anything asks the user.
del /q "%GHJSON%" "%GHINST%" "%GHLATEST%" >nul 2>&1
choice /C YN /M "Addon update available (v%INSTALLED% -> v%LATEST%). Install now (keeps your prices)"
if errorlevel 2 goto :upd_skip
if errorlevel 1 goto :upd_install
goto :upd_skip

:upd_current
echo Addon is up to date (v%INSTALLED%).
goto :done

:upd_install
del /q "%GHZIP%" >nul 2>&1
rmdir /s /q "%GHDIR%" >nul 2>&1
curl.exe -fsSL --max-time 30 -o "%GHZIP%" "%GHZIPURL%" 2>nul
if errorlevel 1 goto :upd_fail
powershell.exe -NoProfile -Command "Expand-Archive -LiteralPath $env:GHZIP -DestinationPath $env:GHDIR -Force"
if errorlevel 1 goto :upd_fail
if not exist "%GHDIR%\ForeverAHTooltip\ForeverAHTooltip.toc" goto :upd_fail
rem Copy the new addon files over this folder - but never Data.lua (it holds the prices downloaded
rem above) and not yet Update-Prices.cmd (that happens last, see below). robocopy exit codes below 8 are fine.
robocopy "%GHDIR%\ForeverAHTooltip" "%~dp0." /e /r:1 /w:1 /xf Data.lua Update-Prices.cmd /njh /njs /ndl /nfl /np
if errorlevel 8 goto :upd_half
echo Updated Forever AH Tooltip to v%LATEST%. Type /reload (or restart WoW if a new file was added).
pause
rem Update-Prices.cmd goes last, from a detached helper that waits a second: this script has to exit
rem before its own file changes, otherwise cmd.exe would read the new file at its old byte offset.
if not exist "%GHDIR%\ForeverAHTooltip\Update-Prices.cmd" goto :upd_clean
start "" /b cmd.exe /c "ping -n 2 127.0.0.1 >nul & copy /y "%GHDIR%\ForeverAHTooltip\Update-Prices.cmd" "%~dp0Update-Prices.cmd" >nul & rmdir /s /q "%GHDIR%" & del /q "%GHZIP%""
exit /b 0

:upd_clean
rmdir /s /q "%GHDIR%" >nul 2>&1
del /q "%GHZIP%" >nul 2>&1
exit /b 0

:upd_skip
echo Skipped addon update.
goto :done

:upd_fail
rmdir /s /q "%GHDIR%" >nul 2>&1
del /q "%GHZIP%" >nul 2>&1
echo Could not fetch a valid addon update - your prices are updated, the addon itself is unchanged. Try again later.
goto :done

:upd_half
rmdir /s /q "%GHDIR%" >nul 2>&1
del /q "%GHZIP%" >nul 2>&1
echo The addon update could not be fully installed - run Update-Prices.cmd again in a minute.
goto :done

:done
del /q "%GHJSON%" "%GHINST%" "%GHLATEST%" >nul 2>&1
pause
exit /b 0

:invalid
echo Downloaded file is invalid - keeping the existing Data.lua. Try again in a few minutes.
goto :fail

:fail
del /q "%NEW%" >nul 2>&1
if "%SILENT%"=="0" pause
exit /b 1
