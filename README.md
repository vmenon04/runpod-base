# runpod-base

[![Build](https://github.com/vmenon04/runpod-base/actions/workflows/build.yml/badge.svg)](https://github.com/vmenon04/runpod-base/actions/workflows/build.yml)
[![Lint](https://github.com/vmenon04/runpod-base/actions/workflows/lint.yml/badge.svg)](https://github.com/vmenon04/runpod-base/actions/workflows/lint.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Run a job from a Git repo on a Runpod GPU, then stop paying for it.

This is a Docker image plus a small CLI, for people who rent GPUs by the hour. A pod clones your repo, builds the repo's own environment with `uv`, runs your command in tmux, pushes the results, and then removes itself. With the stock Runpod PyTorch image, you do those steps by hand and the pod keeps billing until you notice.

## Quickstart

The published image `ghcr.io/vmenon04/runpod-base` is private. Fork this repo first: GitHub Actions builds `ghcr.io/<you>/runpod-base`, and `POD_IMAGE` points the CLI at it (see [Customizing](#customizing)).

```bash
brew install runpod/runpodctl/runpodctl jq
runpodctl doctor                      # saves your API key, registers your SSH key
git clone https://github.com/vmenon04/runpod-base
ln -s "$PWD/runpod-base/pod" /usr/local/bin/pod
```

In the Runpod console, add two secrets: `github_token` (a GitHub token with repo contents read/write) and `HF_TOKEN`. Then, from any pushed project:

```bash
pod up --cmd "python train.py" --on-exit "git add results && git commit -m results && git push" --max-hours 3
```

`pod up` prints the hourly price and the worst-case cost, and asks before it creates anything.

## How it works

```
boot ─▶ clone repo ─▶ uv sync ─▶ RUN_CMD in tmux ─▶ ON_EXIT_CMD ─▶ remove pod
 └───────────── MAX_HOURS watchdog stops the pod regardless ──────────────┘
```

- If `ON_EXIT_CMD` fails, the pod is stopped rather than removed.
- Run `touch ~/.keep-alive` on the pod during the 120-second grace period to cancel the end-of-job stop. The `MAX_HOURS` watchdog ignores it.
- GitHub access uses a credential helper that reads `GITHUB_TOKEN` from the environment. The token is never written to a remote URL or a credentials file.

## What's included

| | |
|---|---|
| Base | `runpod/pytorch` 1.0.7, CUDA 13.0, Ubuntu 24.04, pinned by digest |
| Tools | `uv` 0.14.0, `runpodctl` 3.2.0 (checksum verified), tmux, htop, nvtop, rsync, git-lfs, jq |
| Startup | `/post_start.sh`, called by the base image's `/start.sh` after sshd |
| Helpers | `pod-job` (runs the job and the exit command), `pod-stop` (stops or removes the pod) |

## Configuration

Set on the pod; `pod up` fills these in.

| Variable | Default | |
|---|---|---|
| `GIT_REPO_URL` | | Repo to clone |
| `GIT_REF` | repo default | Branch, tag or commit |
| `RUN_CMD` | | Command to run in tmux session `job` |
| `ON_EXIT_CMD` | | Runs after `RUN_CMD`; sees `JOB_STATUS` and `JOB_LOG` |
| `AUTO_STOP` | `stop` | `stop`, `remove` or `none`. `pod up` uses `remove` when there is no volume |
| `AUTO_STOP_GRACE` | `120` | Seconds before the end-of-job stop |
| `MAX_HOURS` | | Hard limit after boot. `pod up` sets 3 |
| `GITHUB_TOKEN`, `HF_TOKEN` | | Use `{{ RUNPOD_SECRET_github_token }}` and `{{ RUNPOD_SECRET_HF_TOKEN }}` |
| `GIT_USER_NAME`, `GIT_USER_EMAIL` | | Commit identity |
| `ENV_*` | | Written to `<repo>/.env` without the prefix |

| Path | |
|---|---|
| `/workspace/<repo>` | The clone, plus `logs/job-*.log` |
| `/root/.venvs/<repo>` | Virtualenv on container disk, activated in SSH sessions |
| `/var/log/pod-bootstrap.log` | Startup log |

`pod up` exposes port 22 only. With `--volume GB`, `/workspace` lives on a pod volume that survives a stop.

## CLI

| Command | |
|---|---|
| `pod up [--gpu ID] [--cmd CMD] [--on-exit CMD] [--max-hours H]` | Create a pod. Also takes `--cloud`, `--disk`, `--volume`, `--auto-stop`, `--repo`, `--ref`, `--yes` |
| `pod gpus` | 24 to 48 GB GPUs in stock, cheapest first |
| `pod ls`, `pod logs ID`, `pod attach ID`, `pod ssh ID` | Inspect and connect |
| `pod pull ID SRC DST`, `pod push ID SRC DST` | rsync; relative paths are inside the repo on the pod |
| `pod stop ID`, `pod rm ID` | Stop (disk kept, still billed) or remove |

## Customizing

- **Your own image:** fork the repo. GitHub Actions builds `ghcr.io/<owner>/runpod-base` on every push to `main`. Point the CLI at it with `POD_IMAGE`.
- **Defaults:** `POD_IMAGE`, `POD_GPU` and `POD_REGISTRY_AUTH_ID` (needed for a private image) can go in `~/.config/pod.env`.
- **Dependencies:** each project brings its own `uv.lock`, `pyproject.toml` or `requirements.txt`. Nothing project-specific is baked into the image.

## Project structure

```
Dockerfile            image definition
image/post_start.sh   boot hook: watchdog, git, clone, uv sync, start job
image/bin/            pod-job, pod-stop
pod                   local CLI
```

## License

[MIT](LICENSE)
