@echo off
rem The only file anyone needs to double-click. The first time (and after an
rem update or a failed start) it sets everything up; after that it starts the
rem app and opens it in its own window. setup.bat runs this with --setup to
rem switch between Fast and Private mode.
rem
rem Written for someone with nothing installed who can't debug anything: every
rem step either repairs itself on the next double-click or stops with a message
rem saying what to click. Paths reach PowerShell only through environment
rem variables, so a folder name with an apostrophe or brackets can't break it.
setlocal
title UK Rental Law Assistant
pushd "%~dp0"

rem Windows lets you double-click a file inside a ZIP without extracting it; it
rem then runs from a temporary folder with none of the other files beside it.
if not exist "requirements.txt" goto :not_extracted
if not exist "backend\main.py" goto :not_extracted
echo "%CD%" | "%SystemRoot%\System32\find.exe" /i "\Temp1_" >nul && goto :not_extracted

rem Everything installed lives in one folder outside this one. Inside a synced
rem Desktop or Documents folder (OneDrive) ~1GB of Python files would be
rem uploaded and could be locked mid-install, and a deep folder pushes paths
rem past Windows' 260-character limit. A moved or re-downloaded copy of this
rem folder also needs no reinstall, and uninstalling is deleting one folder.
if not defined RAG_LAUNCHER_HOME set "RAG_LAUNCHER_HOME=%LOCALAPPDATA%\UKRentalLawAssistant"
set "APP_HOME=%RAG_LAUNCHER_HOME%"
set "APP_DIR=%CD%"
set "VENV=%APP_HOME%\venv"
set "PY=%APP_HOME%\venv\Scripts\python.exe"
set "APP_LOCK=%APP_HOME%\launcher.lock"
if not defined UV_PYTHON_INSTALL_DIR set "UV_PYTHON_INSTALL_DIR=%APP_HOME%\python"
if not defined UV_CACHE_DIR set "UV_CACHE_DIR=%APP_HOME%\cache"
if not defined HF_HOME set "HF_HOME=%APP_HOME%\huggingface"
if not exist "%APP_HOME%" mkdir "%APP_HOME%" 2>nul
if not exist "%APP_HOME%" goto :fail_home

rem Settings left behind by other Python installs must not leak into this one.
set "PYTHONHOME="
set "PYTHONPATH="
set "PYTHONSTARTUP="
set "VIRTUAL_ENV="
set "CONDA_PREFIX="
set "PYTHONUTF8=1"
set "ANONYMIZED_TELEMETRY=False"
rem Hugging Face warns about symlinks (Windows needs Developer Mode for them)
rem and an optional faster downloader; both read as errors and change nothing.
set "HF_HUB_DISABLE_SYMLINKS_WARNING=1"
set "HF_HUB_DISABLE_XET=1"
rem The app only talks to itself and Ollama on this computer: never via a proxy.
set "NO_PROXY=127.0.0.1,localhost,%NO_PROXY%"
rem Slow connections: the largest download is ~200MB.
set "UV_HTTP_TIMEOUT=300"

rem Windows on ARM (Snapdragon laptops) has no builds of the AI libraries, so it
rem runs the ordinary x64 ones, which Windows emulates.
set "WIN_ARCH=x86_64"
if /i "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "WIN_ARCH=aarch64"
if /i "%PROCESSOR_ARCHITEW6432%"=="ARM64" set "WIN_ARCH=aarch64"
set "PY_REQUEST=3.11"
if "%WIN_ARCH%"=="aarch64" set "PY_REQUEST=cpython-3.11-windows-x86_64-none"

rem One window at a time: a second double-click while this one is busy would
rem install into, or restart, the same app underneath it.
call :take_lock
if errorlevel 3 if not errorlevel 4 goto :busy
set "OWN_LOCK="
if not errorlevel 1 set "OWN_LOCK=1"

set "RUN_SETUP="
if /i "%~1"=="--setup" set "RUN_SETUP=ask"
if not defined RUN_SETUP if not exist ".setup-done" set "RUN_SETUP=keep"
if not defined RUN_SETUP if not exist "%PY%" set "RUN_SETUP=keep"
if not defined RUN_SETUP goto :run_app
call :setup
if errorlevel 1 goto :finish
:run_app
call :launch

:finish
set "RC=%errorlevel%"
if defined OWN_LOCK del "%APP_LOCK%" 2>nul
popd
exit /b %RC%


rem ===================================================================== setup
:setup
echo.
echo  ==============================================================
echo   UK Rental Law Assistant - setting up
echo   The first time takes about 5-15 minutes. No admin rights needed.
echo   Keep this window open: the app opens by itself when it's done.
echo  ==============================================================

rem Running out of space half-way leaves a broken install and a baffling error.
call :free_gb "%APP_HOME%"
set "NEED_GB=3"
if %FREE_GB% LSS 3 goto :fail_space

echo.
echo [1/5] Getting the installer...
call :get_uv
if not defined UV_EXE goto :fail_uv

echo.
echo [2/5] Installing Python and the app's parts (about 1GB to download)...
rem A running copy of the app would hold files the install needs to replace.
call :stop_server
"%PY%" -c "import sys; sys.exit(sys.version_info[:2] != (3, 11))" >nul 2>&1
if not errorlevel 1 goto :have_venv
if exist "%VENV%" rmdir /s /q "%VENV%"
"%UV_EXE%" venv "%VENV%" --python %PY_REQUEST% --managed-python --quiet
if errorlevel 1 goto :fail_packages
:have_venv
"%UV_EXE%" pip install --python "%PY%" -r requirements.txt -c constraints.txt
if errorlevel 1 goto :fail_packages

echo.
echo [3/5] Checking the app's parts work on this computer...
call :check_runtime
if not errorlevel 1 goto :runtime_ok
call :install_vcredist
if errorlevel 1 goto :fail_download
call :check_runtime
if errorlevel 1 goto :fail_runtime
:runtime_ok
echo OK.

echo.
echo [4/5] Fast or Private?
set "MODE="
set "WIZ_ARGS=--keep-existing"
if "%RUN_SETUP%"=="ask" set "WIZ_ARGS="
"%PY%" scripts\setup_wizard.py %WIZ_ARGS%
set "WIZ_RC=%errorlevel%"
if "%WIZ_RC%"=="0" set "MODE=fast"
if "%WIZ_RC%"=="10" set "MODE=private"
if not "%WIZ_RC%"=="0" if not "%WIZ_RC%"=="10" goto :fail_cancelled

echo.
echo [5/5] Downloading the remaining pieces and building the search index...
if not "%MODE%"=="private" goto :search_model
call :private_model
if errorlevel 1 exit /b 1
:search_model
echo Downloading the search model (about 130MB)...
"%PY%" -c "from sentence_transformers import SentenceTransformer; SentenceTransformer('BAAI/bge-small-en-v1.5')"
if errorlevel 1 goto :fail_download

rem The marker is written only after a build finishes, so one interrupted by a
rem closed window is rebuilt. A damaged index folder is cleared and rebuilt.
if exist "data\chroma\.complete" goto :index_ok
echo Building the search index (about a minute)...
rem The first try is quiet: if a damaged index makes it fail, its traceback
rem would only alarm someone, and the retry below fixes it.
"%PY%" ingestion\build_index.py > "%APP_HOME%\index-build.log" 2>&1
if not errorlevel 1 goto :index_built
if exist "data\chroma" rmdir /s /q "data\chroma"
"%PY%" ingestion\build_index.py
if errorlevel 1 goto :fail_index
:index_built
type nul > "data\chroma\.complete"
:index_ok

type nul > ".setup-done"
echo.
echo  ==============================================================
echo   Setup finished.
echo  ==============================================================
exit /b 0


:get_uv
rem uv downloads its own Python and installs the packages: no Python to install
rem by hand, no "Add to PATH" checkbox, no clash with a Python already there. Its
rem own copy lives in the app folder, so nothing else on the computer changes.
set "UV_EXE="
if exist "%APP_HOME%\uv\uv.exe" set "UV_EXE=%APP_HOME%\uv\uv.exe"
if defined UV_EXE exit /b 0
if not exist "%APP_HOME%\uv" mkdir "%APP_HOME%\uv"
curl -L -s -S -f --retry 3 -o "%APP_HOME%\uv\uv.zip" "https://github.com/astral-sh/uv/releases/latest/download/uv-%WIN_ARCH%-pc-windows-msvc.zip"
if not errorlevel 1 "%SystemRoot%\System32\tar.exe" -xf "%APP_HOME%\uv\uv.zip" -C "%APP_HOME%\uv"
del "%APP_HOME%\uv\uv.zip" 2>nul
if exist "%APP_HOME%\uv\uv.exe" set "UV_EXE=%APP_HOME%\uv\uv.exe"
if defined UV_EXE exit /b 0
rem Fallbacks: a uv already on this computer, then uv's own installer.
for %%U in (uv.exe) do set "UV_EXE=%%~$PATH:U"
if not defined UV_EXE if exist "%USERPROFILE%\.local\bin\uv.exe" set "UV_EXE=%USERPROFILE%\.local\bin\uv.exe"
if defined UV_EXE exit /b 0
powershell -NoProfile -ExecutionPolicy Bypass -Command "irm https://astral.sh/uv/install.ps1 | iex"
if exist "%USERPROFILE%\.local\bin\uv.exe" set "UV_EXE=%USERPROFILE%\.local\bin\uv.exe"
exit /b 0


:check_runtime
"%PY%" -c "import torch, onnxruntime, chromadb, sentence_transformers" > "%APP_HOME%\runtime-check.log" 2>&1
exit /b %errorlevel%


:install_vcredist
rem torch and onnxruntime need Microsoft's C++ runtime, which Windows doesn't
rem ship and a new laptop may not have yet. It's the one step that needs a Yes.
echo.
echo  This computer is missing a free Microsoft component the AI library needs
echo  (the Visual C++ runtime). Installing it now.
echo  If Windows asks "Do you want to allow this app to make changes to your
echo  device?", click Yes.
set "VCREDIST=%APP_HOME%\vc_redist.x64.exe"
curl -L -s -S -f --retry 3 -o "%VCREDIST%" "https://aka.ms/vs/17/release/vc_redist.x64.exe"
if errorlevel 1 exit /b 1
powershell -NoProfile -Command "try { $p = Start-Process -FilePath $env:VCREDIST -ArgumentList '/install','/passive','/norestart' -Verb RunAs -Wait -PassThru; exit $p.ExitCode } catch { exit 1223 }"
exit /b 0


:private_model
call :find_ollama
if defined OLLAMA_EXE goto :have_ollama
echo Installing Ollama, which runs the AI model on this computer...
where winget >nul 2>nul && winget install --id Ollama.Ollama -e --silent --accept-package-agreements --accept-source-agreements
call :find_ollama
if defined OLLAMA_EXE goto :have_ollama
rem No winget (older Windows) or it failed: Ollama's own installer instead.
curl -L -s -S -f --retry 3 -o "%APP_HOME%\OllamaSetup.exe" "https://ollama.com/download/OllamaSetup.exe"
if not errorlevel 1 "%APP_HOME%\OllamaSetup.exe" /SILENT /NORESTART
del "%APP_HOME%\OllamaSetup.exe" 2>nul
call :find_ollama
if not defined OLLAMA_EXE goto :fail_ollama
:have_ollama
call :start_ollama
"%OLLAMA_EXE%" list 2>nul | findstr /b /i /c:"qwen3:4b " >nul && exit /b 0
call :free_gb "%USERPROFILE%"
set "NEED_GB=4"
if %FREE_GB% LSS 4 goto :fail_space
echo Downloading the AI model (about 2.5GB)...
"%OLLAMA_EXE%" pull qwen3:4b
if errorlevel 1 goto :fail_download
exit /b 0


rem ==================================================================== launch
:launch
rem Private mode needs Ollama running; Fast mode doesn't use it at all.
set "USE_OLLAMA=1"
if exist ".env" (
    findstr /r /b /i /c:"LLM_PROVIDER=[a-z]" ".env" | findstr /v /i /c:"=ollama" >nul && set "USE_OLLAMA="
)
if defined USE_OLLAMA call :start_ollama

rem Always a fresh server: one left running from before would keep serving the
rem old code or the old Fast/Private setting.
call :stop_server

rem The first free port from 8000: another program may hold 8000, and Hyper-V,
rem WSL and Docker reserve port ranges that look free but refuse the app.
set "PORT="
"%PY%" scripts\free_port.py > "%APP_HOME%\port.txt" 2>nul
set /p PORT=<"%APP_HOME%\port.txt"
if not defined PORT (
    call :problem "No free port was found for the app." "Free a port between 8000 and 8099, then double-click start.bat again."
    exit /b 1
)

rem The search model was downloaded during setup. Loading it from disk lets a
rem Private-mode app start with no internet, and never wait on a slow one.
set "HF_HUB_OFFLINE="
"%PY%" -c "import sys; from huggingface_hub import try_to_load_from_cache as c; sys.exit(not isinstance(c('BAAI/bge-small-en-v1.5', 'config.json'), str))" >nul 2>&1
if not errorlevel 1 set "HF_HUB_OFFLINE=1"

echo.
echo Starting the app - the first start after setup can take a minute or two...
if not exist logs mkdir logs
del "logs\server.log" "logs\server-errors.log" 2>nul
del "%APP_HOME%\server.pid" 2>nul
set "ENV_FLAG="
if exist ".env" set "ENV_FLAG=1"
powershell -NoProfile -Command "$a = @('-m','uvicorn','main:app','--host','127.0.0.1','--port',$env:PORT); if ($env:ENV_FLAG) { $a += @('--env-file','..\.env') }; $p = Start-Process -FilePath $env:PY -ArgumentList $a -WorkingDirectory ($env:APP_DIR + '\backend') -WindowStyle Hidden -RedirectStandardOutput ($env:APP_DIR + '\logs\server.log') -RedirectStandardError ($env:APP_DIR + '\logs\server-errors.log') -PassThru; Set-Content -LiteralPath ($env:APP_HOME + '\server.pid') -Value $p.Id"
set "SERVER_PID="
if exist "%APP_HOME%\server.pid" set /p SERVER_PID=<"%APP_HOME%\server.pid"

set /a WAITED=0
:wait_for_server
curl -s -f -o nul -m 2 --noproxy "*" "http://127.0.0.1:%PORT%/health" && goto :open_app
rem Stop waiting as soon as the server has quit: its log says why.
if defined SERVER_PID (
    tasklist /fi "PID eq %SERVER_PID%" /nh 2>nul | "%SystemRoot%\System32\find.exe" /i "python" >nul || goto :fail_start
)
set /a WAITED+=1
if %WAITED% geq 240 goto :fail_start
set /a DOT=WAITED %% 5
if %DOT%==0 <nul set /p "=."
ping -n 2 127.0.0.1 >nul
goto :wait_for_server

:open_app
echo.
rem A one-off query value so the page is always fetched fresh: a cached
rem index.html references the old script and stylesheet, which silently pairs
rem an old interface with a new backend after an update.
set "APP_URL=http://127.0.0.1:%PORT%/?launch=%RANDOM%%RANDOM%"
if "%RAG_LAUNCHER_NO_BROWSER%"=="1" (
    echo Ready at %APP_URL%
    exit /b 0
)
rem A clean app-style window (no address bar or tabs) if Edge is available.
set "EDGE_EXE=%ProgramFiles(x86)%\Microsoft\Edge\Application\msedge.exe"
if not exist "%EDGE_EXE%" set "EDGE_EXE=%ProgramFiles%\Microsoft\Edge\Application\msedge.exe"
if exist "%EDGE_EXE%" (
    start "" "%EDGE_EXE%" --app=%APP_URL%
) else (
    start "" "%APP_URL%"
)
echo The app is open in its own window. This window can be closed.
echo (If the app window closes, it's at %APP_URL% in any browser.)
exit /b 0


rem =================================================================== helpers
:take_lock
rem Exit code 0: taken. 2: this window already holds it. 3: another open
rem launcher window holds it. Anything unexpected lets the launch go ahead: a
rem false "busy" would lock someone out of the app for good. A lock left by a
rem closed window is noticed (its process is gone) and taken over.
powershell -NoProfile -Command "$f = $env:APP_LOCK; try { $me = [string](Get-CimInstance Win32_Process -Filter ('ProcessId=' + $PID)).ParentProcessId } catch { exit 0 }; for ($i = 0; $i -lt 3; $i++) { try { $s = [IO.File]::Open($f, 'CreateNew', 'Write'); $b = [Text.Encoding]::ASCII.GetBytes($me); $s.Write($b, 0, $b.Length); $s.Close(); exit 0 } catch { if (-not (Test-Path -LiteralPath $f)) { exit 0 } }; $o = Get-Content -LiteralPath $f -TotalCount 1 -ErrorAction SilentlyContinue; if ($o -eq $me) { exit 2 }; if (-not $o) { $age = ((Get-Date) - (Get-Item -LiteralPath $f).LastWriteTime).TotalSeconds; if ($age -lt 10) { exit 3 } }; $p = $null; if ($o -match '^[0-9]+$') { $p = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $o) -ErrorAction SilentlyContinue }; if ($p -and $p.Name -eq 'cmd.exe' -and $p.CommandLine -match '(start|setup)\.bat') { exit 3 }; Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }; exit 0"
exit /b %errorlevel%


:stop_server
rem Stop only the recorded launcher worker and its Windows venv child.
powershell -NoProfile -Command "$f = Join-Path $env:APP_HOME 'server.pid'; $id = Get-Content -LiteralPath $f -TotalCount 1 -ErrorAction SilentlyContinue; if ($id -match '^[0-9]+$') { $p = Get-CimInstance Win32_Process -Filter ('ProcessId=' + $id) -ErrorAction SilentlyContinue; if ($p.Name -eq 'python.exe' -and $p.CommandLine -like '*-m uvicorn main:app --host 127.0.0.1*') { taskkill /PID $id /T /F 2>$null | Out-Null; Wait-Process -Id $id -Timeout 10 -ErrorAction SilentlyContinue } }; Remove-Item -LiteralPath $f -ErrorAction SilentlyContinue"
exit /b 0


:find_ollama
set "OLLAMA_EXE="
for %%O in (ollama.exe) do set "OLLAMA_EXE=%%~$PATH:O"
if not defined OLLAMA_EXE if exist "%LOCALAPPDATA%\Programs\Ollama\ollama.exe" set "OLLAMA_EXE=%LOCALAPPDATA%\Programs\Ollama\ollama.exe"
exit /b 0


:start_ollama
curl -s -o nul -m 2 --noproxy "*" http://127.0.0.1:11434/api/tags && exit /b 0
if not defined OLLAMA_EXE call :find_ollama
if not defined OLLAMA_EXE exit /b 0
powershell -NoProfile -Command "Start-Process -FilePath $env:OLLAMA_EXE -ArgumentList 'serve' -WindowStyle Hidden"
for /l %%i in (1,1,30) do (
    ping -n 2 127.0.0.1 >nul
    curl -s -o nul -m 2 --noproxy "*" http://127.0.0.1:11434/api/tags && exit /b 0
)
exit /b 0


:free_gb
rem Free space in whole GB on the drive holding %1. If it can't be read, 999:
rem better to try the install than to refuse it on a guess.
set "FREE_GB="
set "CHECK_PATH=%~1"
for /f "delims=" %%G in ('powershell -NoProfile -Command "try { $q = (Split-Path -Qualifier $env:CHECK_PATH).TrimEnd(':'); [int][math]::Floor((Get-PSDrive -Name $q -ErrorAction Stop).Free / 1GB) } catch { }"') do set "FREE_GB=%%G"
if not defined FREE_GB set "FREE_GB=999"
echo %FREE_GB%| findstr /r "^[0-9][0-9]*$" >nul || set "FREE_GB=999"
exit /b 0


rem ================================================================== problems
:problem
echo.
echo  --------------------------------------------------------------
echo   PROBLEM: %~1
echo   %~2
echo  --------------------------------------------------------------
pause
exit /b 0

:not_extracted
call :problem "This was opened from inside the downloaded ZIP file." "Close this window, right-click the ZIP file, choose Extract All, then double-click start.bat in the new folder."
popd
exit /b 1

:busy
echo.
echo  The app is already starting in another window - use that one.
echo  This window closes by itself in a few seconds.
ping -n 8 127.0.0.1 >nul
popd
exit /b 0

:fail_home
call :problem "Couldn't create the app's folder." "Restart the computer, then double-click start.bat again."
popd
exit /b 1

:fail_space
call :problem "This computer is nearly out of disk space: %FREE_GB%GB free, about %NEED_GB%GB needed." "Empty the Recycle Bin or delete some large files, then double-click start.bat again."
exit /b 1

:fail_uv
call :problem "Couldn't download the installer." "Check the internet connection, then double-click start.bat again."
exit /b 1

:fail_packages
call :problem "Couldn't install the app's parts." "Check the internet connection, restart the computer, then double-click start.bat again. It carries on where it stopped."
exit /b 1

:fail_runtime
call :problem "The app's AI library won't start on this computer." "Restart the computer, then double-click start.bat again. If Windows asks for permission, click Yes."
exit /b 1

:fail_cancelled
call :problem "Setup stopped before the question was answered." "Double-click start.bat whenever you're ready to carry on."
exit /b 1

:fail_ollama
start "" https://ollama.com/download
call :problem "Couldn't install Ollama automatically." "Install it from the page that just opened, then double-click start.bat again."
exit /b 1

:fail_download
call :problem "A download didn't finish." "Check the internet connection, then double-click start.bat again. It picks up where it stopped."
exit /b 1

:fail_index
call :problem "Couldn't build the search index." "Restart the computer, then double-click start.bat again."
exit /b 1

:fail_start
rem The next double-click re-checks and repairs the install before starting.
del ".setup-done" 2>nul
call :stop_server
echo.
echo  --------------------------------------------------------------
echo   The app didn't start. Its last log lines, for anyone helping:
echo  --------------------------------------------------------------
powershell -NoProfile -Command "Get-Content -LiteralPath ($env:APP_DIR + '\logs\server-errors.log') -Tail 15 -ErrorAction SilentlyContinue"
call :problem "The app didn't start." "Restart the computer, then double-click start.bat again: it checks and repairs the install first."
exit /b 1
