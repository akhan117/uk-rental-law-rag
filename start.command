#!/bin/bash
# The only file anyone needs to double-click. The first time (and after an
# update or a failed start) it sets everything up; after that it starts the app
# and opens it in its own window. setup.command runs this with --setup to
# switch between Fast and Private mode.
#
# Written for someone with nothing installed who can't debug anything: every
# step either repairs itself on the next double-click or stops with a message
# saying what to click. Runs on macOS's own bash 3.2.
cd "$(dirname "$0")" || exit 1

problem() {
    echo
    echo " --------------------------------------------------------------"
    echo "  PROBLEM: $1"
    echo "  $2"
    echo " --------------------------------------------------------------"
    read -r -p "Press return to close..."
    exit 1
}

if [ ! -f requirements.txt ] || [ ! -f backend/main.py ]; then
    problem "Some of the app's files are missing next to start.command." \
        "Double-click the downloaded ZIP file to unzip it, then double-click start.command in the new folder."
fi

# Everything installed lives in one folder outside this one: an iCloud-synced
# Desktop or Documents folder would upload ~1GB of Python files, and "Optimise
# Mac Storage" can later remove them. A moved or re-downloaded copy of this
# folder also needs no reinstall, and uninstalling is deleting one folder.
APP_HOME="${RAG_LAUNCHER_HOME:-$HOME/Library/Application Support/UKRentalLawAssistant}"
APP_DIR="$(pwd)"
VENV="$APP_HOME/venv"
PY="$VENV/bin/python"
LOCK="$APP_HOME/launcher.lock"
export UV_PYTHON_INSTALL_DIR="${UV_PYTHON_INSTALL_DIR:-$APP_HOME/python}"
export UV_CACHE_DIR="${UV_CACHE_DIR:-$APP_HOME/cache}"
export HF_HOME="${HF_HOME:-$APP_HOME/huggingface}"
mkdir -p "$APP_HOME" || problem "Couldn't create the app's folder." \
    "Restart the Mac, then double-click start.command again."

# Settings left behind by other Python installs must not leak into this one.
unset PYTHONHOME PYTHONPATH PYTHONSTARTUP VIRTUAL_ENV CONDA_PREFIX
export ANONYMIZED_TELEMETRY=False
# Hugging Face warns about an optional faster downloader; it reads as an error
# and changes nothing.
export HF_HUB_DISABLE_XET=1
# The app only talks to itself and Ollama on this Mac: never via a proxy.
export NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}" no_proxy="127.0.0.1,localhost${no_proxy:+,$no_proxy}"
# Slow connections: the largest download is ~200MB.
export UV_HTTP_TIMEOUT=300

# One window at a time: a second double-click while this one is busy would
# install into, or restart, the same app underneath it. A lock left by a closed
# window is noticed (its process is gone) and taken over.
take_lock() {
    local i old
    for i in 1 2 3; do
        if ( set -o noclobber; echo "$$" > "$LOCK" ) 2>/dev/null; then return 0; fi
        old="$(head -n 1 "$LOCK" 2>/dev/null)"
        [ "$old" = "$$" ] && return 0
        if [ -z "$old" ]; then sleep 1; continue; fi
        if kill -0 "$old" 2>/dev/null && ps -p "$old" -o command= 2>/dev/null | grep -q 'start\.command'; then
            return 1
        fi
        rm -f "$LOCK"
    done
    return 0
}
if ! take_lock; then
    echo
    echo " The app is already starting in another window - use that one."
    echo " This window closes by itself in a few seconds."
    sleep 6
    exit 0
fi
trap '[ "$(head -n 1 "$LOCK" 2>/dev/null)" = "$$" ] && rm -f "$LOCK"' EXIT

free_gb() {  # free space in whole GB where $1 lives; 999 if it can't be read
    local kb
    kb="$(df -Pk "$1" 2>/dev/null | awk 'NR==2 {print $4}')"
    case "$kb" in ''|*[!0-9]*) echo 999 ;; *) echo $((kb / 1048576)) ;; esac
}

find_ollama() {
    local c
    for c in "$(command -v ollama)" /usr/local/bin/ollama /opt/homebrew/bin/ollama \
             /Applications/Ollama.app/Contents/Resources/ollama; do
        if [ -n "$c" ] && [ -x "$c" ]; then echo "$c"; return; fi
    done
}

start_ollama() {
    curl -s -m 2 --noproxy '*' http://127.0.0.1:11434/api/tags >/dev/null 2>&1 && return
    [ -n "$OLLAMA_EXE" ] || OLLAMA_EXE="$(find_ollama)"
    [ -n "$OLLAMA_EXE" ] || return
    nohup "$OLLAMA_EXE" serve >/dev/null 2>&1 &
    for _ in $(seq 1 30); do
        sleep 1
        curl -s -m 2 --noproxy '*' http://127.0.0.1:11434/api/tags >/dev/null 2>&1 && return
    done
}

stop_server() {
    local pid
    pid="$(cat "$APP_HOME/server.pid" 2>/dev/null)"
    rm -f "$APP_HOME/server.pid"
    case "$pid" in ''|*[!0-9]*) return 0 ;; esac
    case "$(ps -p "$pid" -o command= 2>/dev/null)" in
        *"$PY -m uvicorn main:app --host 127.0.0.1"*) ;;
        *) return 0 ;;
    esac
    kill "$pid" 2>/dev/null
    for _ in $(seq 1 10); do
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 1
    done
    kill -9 "$pid" 2>/dev/null
    return 0
}

get_uv() {
    # uv downloads its own Python and installs the packages: no Python to
    # install by hand and no clash with one already there. Its own copy lives
    # in the app folder, so nothing else on the Mac changes.
    UV_EXE=""
    [ -x "$APP_HOME/uv/uv" ] && { UV_EXE="$APP_HOME/uv/uv"; return; }
    local arch=aarch64
    [ "$(uname -m)" = "x86_64" ] && arch=x86_64
    mkdir -p "$APP_HOME/uv"
    curl -LsSf --retry 3 "https://github.com/astral-sh/uv/releases/latest/download/uv-$arch-apple-darwin.tar.gz" \
        | tar -xz -C "$APP_HOME/uv" --strip-components=1 2>/dev/null
    [ -x "$APP_HOME/uv/uv" ] && { UV_EXE="$APP_HOME/uv/uv"; return; }
    # Fallbacks: a uv already on this Mac, then uv's own installer.
    UV_EXE="$(command -v uv || true)"
    [ -z "$UV_EXE" ] && [ -x "$HOME/.local/bin/uv" ] && UV_EXE="$HOME/.local/bin/uv"
    if [ -z "$UV_EXE" ]; then
        curl -LsSf https://astral.sh/uv/install.sh | sh
        [ -x "$HOME/.local/bin/uv" ] && UV_EXE="$HOME/.local/bin/uv"
    fi
}

private_model() {
    OLLAMA_EXE="$(find_ollama)"
    if [ -z "$OLLAMA_EXE" ]; then
        echo "Installing Ollama, which runs the AI model on this Mac..."
        if command -v brew >/dev/null 2>&1; then
            brew install --cask ollama
        else
            local tmp
            tmp="$(mktemp -d)"
            curl -fL --retry 3 -o "$tmp/Ollama.zip" https://ollama.com/download/Ollama-darwin.zip \
                && unzip -q -o "$tmp/Ollama.zip" -d /Applications
            rm -rf "$tmp"
        fi
        OLLAMA_EXE="$(find_ollama)"
    fi
    if [ -z "$OLLAMA_EXE" ]; then
        open https://ollama.com/download
        problem "Couldn't install Ollama automatically." \
            "Install it from the page that just opened, then double-click start.command again."
    fi
    start_ollama
    "$OLLAMA_EXE" list 2>/dev/null | grep -q '^qwen3:4b ' && return
    [ "$(free_gb "$HOME")" -ge 4 ] || problem "This Mac is nearly out of disk space: about 4GB is needed." \
        "Empty the Bin or delete some large files, then double-click start.command again."
    echo "Downloading the AI model (about 2.5GB)..."
    "$OLLAMA_EXE" pull qwen3:4b || problem "A download didn't finish." \
        "Check the internet connection, then double-click start.command again. It picks up where it stopped."
}

setup() {
    echo
    echo " =============================================================="
    echo "  UK Rental Law Assistant - setting up"
    echo "  The first time takes about 5-15 minutes. No admin password needed."
    echo "  Keep this window open: the app opens by itself when it's done."
    echo " =============================================================="

    # Running out of space half-way leaves a broken install and a baffling error.
    [ "$(free_gb "$APP_HOME")" -ge 3 ] || problem "This Mac is nearly out of disk space: about 3GB is needed." \
        "Empty the Bin or delete some large files, then double-click start.command again."

    echo
    echo "[1/5] Getting the installer..."
    get_uv
    [ -n "$UV_EXE" ] || problem "Couldn't download the installer." \
        "Check the internet connection, then double-click start.command again."

    echo
    echo "[2/5] Installing Python and the app's parts (about 1GB to download)..."
    # A running copy of the app would hold files the install needs to replace.
    stop_server
    if ! "$PY" -c "import sys; sys.exit(sys.version_info[:2] != (3, 11))" >/dev/null 2>&1; then
        rm -rf "$VENV"
        "$UV_EXE" venv "$VENV" --python 3.11 --managed-python --quiet || problem "Couldn't install Python." \
            "Check the internet connection, then double-click start.command again."
    fi
    "$UV_EXE" pip install --python "$PY" -r requirements.txt -c constraints.txt \
        || problem "Couldn't install the app's parts." \
            "Check the internet connection, then double-click start.command again. It carries on where it stopped."

    echo
    echo "[3/5] Checking the app's parts work on this Mac..."
    "$PY" -c "import torch, onnxruntime, chromadb, sentence_transformers" >"$APP_HOME/runtime-check.log" 2>&1 \
        || problem "The app's AI library won't start on this Mac." \
            "Restart the Mac, then double-click start.command again."
    echo "OK."

    echo
    echo "[4/5] Fast or Private?"
    local wiz_args="--keep-existing" mode
    [ "$RUN_SETUP" = ask ] && wiz_args=""
    "$PY" scripts/setup_wizard.py $wiz_args
    case $? in
        0) mode=fast ;;
        10) mode=private ;;
        *) problem "Setup stopped before the question was answered." \
            "Double-click start.command whenever you're ready to carry on." ;;
    esac

    echo
    echo "[5/5] Downloading the remaining pieces and building the search index..."
    [ "$mode" = private ] && private_model
    echo "Downloading the search model (about 130MB)..."
    "$PY" -c "from sentence_transformers import SentenceTransformer; SentenceTransformer('BAAI/bge-small-en-v1.5')" \
        || problem "A download didn't finish." \
            "Check the internet connection, then double-click start.command again. It picks up where it stopped."

    # The marker is written only after a build finishes, so one interrupted by a
    # closed window is rebuilt. A damaged index folder is cleared and rebuilt.
    if [ ! -f data/chroma/.complete ]; then
        echo "Building the search index (about a minute)..."
        # The first try is quiet: if a damaged index makes it fail, its traceback
        # would only alarm someone, and the retry below fixes it.
        if ! "$PY" ingestion/build_index.py >"$APP_HOME/index-build.log" 2>&1; then
            rm -rf data/chroma
            "$PY" ingestion/build_index.py || problem "Couldn't build the search index." \
                "Restart the Mac, then double-click start.command again."
        fi
        touch data/chroma/.complete
    fi

    touch .setup-done
    # A downloaded copy carries macOS's quarantine flag, which makes every script
    # in it ask for permission again. The person has already approved this folder.
    xattr -dr com.apple.quarantine . 2>/dev/null || true
    echo
    echo " =============================================================="
    echo "  Setup finished."
    echo " =============================================================="
}

RUN_SETUP=""
[ "$1" = "--setup" ] && RUN_SETUP=ask
[ -z "$RUN_SETUP" ] && { [ ! -f .setup-done ] || [ ! -x "$PY" ]; } && RUN_SETUP=keep
[ -n "$RUN_SETUP" ] && setup

# Private mode needs Ollama running; Fast mode doesn't use it at all.
if ! { [ -f .env ] && grep -Eiq '^LLM_PROVIDER=[a-z]' .env && ! grep -Eiq '^LLM_PROVIDER=ollama' .env; }; then
    start_ollama
fi

# Always a fresh server: one left running from before would keep serving the
# old code or the old Fast/Private setting.
stop_server

# The first free port from 8000: another program may already hold 8000.
PORT="$("$PY" scripts/free_port.py 2>/dev/null)"
case "$PORT" in
    ''|*[!0-9]*) problem "No free port was found for the app." \
        "Free a port between 8000 and 8099, then double-click start.command again." ;;
esac

# The search model was downloaded during setup. Loading it from disk lets a
# Private-mode app start with no internet, and never wait on a slow one.
unset HF_HUB_OFFLINE
"$PY" -c "import sys; from huggingface_hub import try_to_load_from_cache as c; sys.exit(not isinstance(c('BAAI/bge-small-en-v1.5', 'config.json'), str))" \
    >/dev/null 2>&1 && export HF_HUB_OFFLINE=1

echo
echo "Starting the app - the first start after setup can take a minute or two..."
mkdir -p logs
ENV_ARGS=()
[ -f .env ] && ENV_ARGS=(--env-file ../.env)
(cd backend || exit 1
 nohup "$PY" -m uvicorn main:app --host 127.0.0.1 --port "$PORT" \
    "${ENV_ARGS[@]}" >../logs/server.log 2>&1 & echo $! >"$APP_HOME/server.pid")
SERVER_PID="$(cat "$APP_HOME/server.pid" 2>/dev/null)"

started=0
for i in $(seq 1 240); do
    if curl -s -f -m 2 --noproxy '*' "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then started=1; break; fi
    # Stop waiting as soon as the server has quit: its log says why.
    if [ -n "$SERVER_PID" ] && ! kill -0 "$SERVER_PID" 2>/dev/null; then break; fi
    [ $((i % 5)) -eq 0 ] && printf "."
    sleep 1
done
echo
if [ "$started" != 1 ]; then
    # The next double-click re-checks and repairs the install before starting.
    rm -f .setup-done
    stop_server
    echo " --------------------------------------------------------------"
    echo "  The app didn't start. Its last log lines, for anyone helping:"
    echo " --------------------------------------------------------------"
    tail -n 15 logs/server.log
    problem "The app didn't start." \
        "Restart the Mac, then double-click start.command again: it checks and repairs the install first."
fi

# A one-off query value so the page is always fetched fresh: a cached
# index.html references the old script and stylesheet, which silently pairs an
# old interface with a new backend after an update.
APP_URL="http://127.0.0.1:$PORT/?launch=$RANDOM$RANDOM"

if [ "${RAG_LAUNCHER_NO_BROWSER:-}" = 1 ]; then
    echo "Ready at $APP_URL"
    exit 0
fi

if [ -d "/Applications/Google Chrome.app" ]; then
    open -na "Google Chrome" --args --app="$APP_URL"
elif [ -d "/Applications/Microsoft Edge.app" ]; then
    open -na "Microsoft Edge" --args --app="$APP_URL"
else
    open "$APP_URL"
fi
echo "The app is open in its own window. This window can be closed."
echo "(If the app window closes, it's at $APP_URL in any browser.)"
