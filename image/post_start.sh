#!/bin/bash
# Runs once per container start, after the base image has started sshd/Jupyter
# (the base /start.sh calls this hook, then sleeps forever).
#
# The base runs with `set -e`, so this script must never exit non-zero: a failure
# here would kill the container and lock you out. Every step logs and carries on.
#
# Environment (set on the pod or template):
#   GIT_REPO_URL     https://github.com/<you>/<repo>.git   (required for clone)
#   GIT_REF          branch/tag/commit to check out (default: repo default branch)
#   GITHUB_TOKEN     for private repos/push; use {{ RUNPOD_SECRET_github_token }}
#   HF_TOKEN         Hugging Face token; use {{ RUNPOD_SECRET_HF_TOKEN }}
#   GIT_USER_NAME / GIT_USER_EMAIL   commit identity (nothing is baked into the image)
#   RUN_CMD          command to run in tmux session "job" after setup
#   ON_EXIT_CMD      command run after RUN_CMD (e.g. push results); its failure blocks removal
#   AUTO_STOP        after RUN_CMD: stop (default) | remove | none
#   AUTO_STOP_GRACE  seconds to wait before stopping (default 120; `touch ~/.keep-alive` cancels)
#   MAX_HOURS        hard budget guard: stop the pod this many hours after boot, job or not
#                    (~/.keep-alive does not cancel it)
#   ENV_*            written to <repo>/.env without the prefix

set -uo pipefail
LOG=/var/log/pod-bootstrap.log
exec > >(tee -a "$LOG") 2>&1
echo "==> bootstrap $(date -u +%FT%TZ) pod=${RUNPOD_POD_ID:-?}"

# Work under /workspace (pod volume or network volume: survives stop/start) when present.
WORK_ROOT=/root
[ -d /workspace ] && [ -w /workspace ] && WORK_ROOT=/workspace

write_env() {
    # Variables for SSH sessions and the job. /etc/rp_environment (from the base) holds
    # the pod's own env; this file adds ours and is sourced after it.
    {
        echo "export HF_HOME=\${HF_HOME:-$WORK_ROOT/.cache/huggingface}"
        echo "export UV_CACHE_DIR=/root/.cache/uv UV_LINK_MODE=copy HF_HUB_ENABLE_HF_TRANSFER=1"
        [ -n "${REPO_DIR:-}" ] && echo "export REPO_DIR=$REPO_DIR"
        [ -n "${VENV:-}" ] && echo "export UV_PROJECT_ENVIRONMENT=$VENV VIRTUAL_ENV=$VENV PATH=$VENV/bin:\$PATH"
    } > /etc/pod-env.sh
    grep -q 'source /etc/pod-env.sh' ~/.bashrc 2>/dev/null || echo 'source /etc/pod-env.sh' >> ~/.bashrc
}

setup_git() {
    git config --global init.defaultBranch main
    [ -n "${GIT_USER_NAME:-}" ] && git config --global user.name "$GIT_USER_NAME"
    [ -n "${GIT_USER_EMAIL:-}" ] && git config --global user.email "$GIT_USER_EMAIL"
    # The token is read from the environment each time git asks: it never lands in a
    # remote URL or a credentials file.
    # shellcheck disable=SC2016  # expanded by git's helper shell, not here
    git config --global credential.https://github.com.helper \
        '!f() { test "$1" = get && echo username=x-access-token && echo "password=${GITHUB_TOKEN}"; }; f'
    echo "==> GITHUB_TOKEN $([ -n "${GITHUB_TOKEN:-}" ] && echo set || echo EMPTY), HF_TOKEN $([ -n "${HF_TOKEN:-}" ] && echo set || echo EMPTY)"
}

sync_repo() {
    [ -n "${GIT_REPO_URL:-}" ] || { echo "==> GIT_REPO_URL unset: no repo cloned"; return 0; }
    REPO_DIR="$WORK_ROOT/$(basename -s .git "$GIT_REPO_URL")"
    if [ -d "$REPO_DIR/.git" ]; then
        cd "$REPO_DIR" || return 1
        if [ -z "$(git status --porcelain)" ]; then
            git fetch --all --prune && { [ -z "${GIT_REF:-}" ] || git checkout "$GIT_REF"; } \
                && { git symbolic-ref -q HEAD >/dev/null && git pull --ff-only || true; }
        else
            echo "==> $REPO_DIR has local changes: left untouched"
        fi
    else
        git clone "$GIT_REPO_URL" "$REPO_DIR" || return 1
        cd "$REPO_DIR" || return 1
        [ -z "${GIT_REF:-}" ] || git checkout "$GIT_REF"
    fi
    echo "==> $REPO_DIR at $(git rev-parse --short HEAD)"
    grep -q "cd $REPO_DIR" ~/.bashrc || echo "cd $REPO_DIR" >> ~/.bashrc
    umask 077
    : > .env
    [ -n "${HF_TOKEN:-}" ] && echo "HF_TOKEN=${HF_TOKEN}" >> .env
    for var in $(compgen -e | grep '^ENV_' || true); do echo "${var#ENV_}=${!var}" >> .env; done
    umask 022
}

build_env() {
    [ -n "${REPO_DIR:-}" ] || return 0
    cd "$REPO_DIR" || return 1
    # The venv lives on container disk (fast, local), not on a network volume.
    VENV="/root/.venvs/$(basename "$REPO_DIR")"
    export UV_PROJECT_ENVIRONMENT="$VENV"
    if [ -f uv.lock ]; then
        echo "==> uv sync --frozen"; uv sync --frozen
    elif [ -f pyproject.toml ]; then
        echo "==> uv sync (no lock file)"; uv sync
    elif [ -f requirements.txt ]; then
        echo "==> uv pip install -r requirements.txt"
        uv venv "$VENV" && VIRTUAL_ENV="$VENV" uv pip install -r requirements.txt
    else
        echo "==> no Python project files: skipping environment"; VENV=""
    fi
}

start_watchdog() {
    [ -n "${MAX_HOURS:-}" ] || return 0
    local secs
    secs=$(awk "BEGIN{print int(${MAX_HOURS} * 3600)}")
    echo "==> watchdog: pod stops in ${MAX_HOURS}h"
    AUTO_STOP_GRACE=0 POD_STOP_FORCE=1 setsid nohup bash -c "sleep $secs; /usr/local/bin/pod-stop 'MAX_HOURS=${MAX_HOURS} reached'" \
        >> /var/log/pod-watchdog.log 2>&1 < /dev/null &
}

start_watchdog                      # first, so a hung setup still cannot bill forever
setup_git
sync_repo || echo "==> ERROR: repo sync failed (check GIT_REPO_URL / GITHUB_TOKEN)"
build_env || { echo "==> ERROR: environment build failed"; VENV=""; }
write_env
if [ -n "${RUN_CMD:-}" ] && [ -n "${REPO_DIR:-}" ]; then
    tmux new-session -d -s job "/usr/local/bin/pod-job"
    echo "==> job started in tmux session 'job' (tmux attach -t job; log under $REPO_DIR/logs/)"
fi
echo "==> bootstrap done"
exit 0
