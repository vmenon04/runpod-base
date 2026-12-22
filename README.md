# runpod-base

Disposable GPU pods for research jobs on [Runpod](https://www.runpod.io).

```bash
pod up --cmd "python train.py" --on-exit "scripts/push.sh" --max-hours 3
```

The pod clones your repo, runs `uv sync`, runs the job in tmux, pushes the results, then removes itself.
Tokens come from Runpod secrets, and nothing personal goes into the image.

## How it works

```
boot ─▶ clone GIT_REPO_URL ─▶ uv sync ─▶ RUN_CMD (tmux) ─▶ ON_EXIT_CMD ─▶ remove
  └──────────────── MAX_HOURS watchdog: stops the pod no matter what ────────────────┘
```

- **One image, any project.** Dependencies come from each repo's `uv.lock`, `pyproject.toml` or `requirements.txt`.
- **Built on `runpod/pytorch`** (CUDA 13), so SSH and the web terminal work as usual.
- **Fails safe.** If `ON_EXIT_CMD` fails, the pod stops instead of being removed, so nothing is lost. Run `touch ~/.keep-alive` within two minutes to cancel a pending stop.

## Setup

```bash
brew install runpod/runpodctl/runpodctl && runpodctl doctor   # API key + SSH key
ln -s "$PWD/pod" /usr/local/bin/pod
```

In the Runpod console, add the secrets `github_token` (repo contents read/write) and `HF_TOKEN`.
If your image is private, also add registry credentials and set `POD_REGISTRY_AUTH_ID` in `~/.config/pod.env`.

## Usage

Run `pod` from inside a project whose branch is pushed.

| Command | |
|---|---|
| `pod up [--gpu ID] [--cmd CMD] [--on-exit CMD] [--max-hours H]` | Create a pod. Prints the hourly and worst-case price, then asks before creating it |
| `pod gpus` | 24–48 GB GPUs in stock, cheapest first |
| `pod ls` · `pod logs ID` · `pod attach ID` · `pod ssh ID` | Watch and connect |
| `pod pull ID SRC DST` · `pod push ID SRC DST` | rsync. Relative paths resolve inside the repo on the pod |
| `pod stop ID` · `pod rm ID` | Stop (disk kept, still billed) · remove |

`pod up` also takes `--cloud SECURE|COMMUNITY`, `--disk GB`, `--volume GB`, `--auto-stop stop|remove|none`, `--repo`, `--ref` and `--yes`.

## Pod environment

| Variable | |
|---|---|
| `GIT_REPO_URL`, `GIT_REF` | Repo to clone and the ref to check out |
| `RUN_CMD`, `ON_EXIT_CMD` | The job, and what runs after it |
| `AUTO_STOP` | `remove` (default with no volume), `stop`, or `none` |
| `MAX_HOURS` | Hard wall-clock limit |
| `GITHUB_TOKEN`, `HF_TOKEN` | Read from Runpod secrets. Git gets the token through a credential helper, and it is never written to disk |
| `ENV_*` | Written to `<repo>/.env` without the prefix |

On the pod, the repo is at `/workspace/<repo>` and the virtualenv at `/root/.venvs/<repo>`; SSH sessions start with it activated.
Logs are in `/var/log/pod-bootstrap.log` and `<repo>/logs/`.

## Fork it

GitHub Actions builds `ghcr.io/<owner>/runpod-base` on every push to `main`.
Point `pod` at your copy with `POD_IMAGE=ghcr.io/<you>/runpod-base:latest`.

## License

[MIT](LICENSE)
