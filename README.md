# runpod-base

One image for short-lived Runpod research pods. A pod boots, clones your repo, builds
the repo's own Python environment, optionally runs a job, and then stops or removes
itself. Create pods from your laptop with the `pod` script, and throw them away freely.

Image: `ghcr.io/vmenon04/runpod-base:latest`. It is private and built by GitHub Actions on
every push to `main`.

## What changed from the preference-falsification image

| Before | Now |
|---|---|
| One image per project, with its deps baked in | One generic image. Each project brings its own `uv.lock` / `pyproject.toml` / `requirements.txt` |
| `python:slim` base with hand-rolled sshd | Runpod's PyTorch base (CUDA 13). SSH, web terminal and Jupyter work as usual |
| Token in the clone URL + `credential.helper store` (written to disk) | A credential helper reads `GITHUB_TOKEN` from the environment when git needs it |
| Git email baked into the image | `GIT_USER_NAME` / `GIT_USER_EMAIL` set per pod |
| The pod idles and bills until you notice | `RUN_CMD` runs in tmux. When it finishes, `ON_EXIT_CMD` runs, then the pod stops or removes itself |
| No spend limit | `MAX_HOURS` stops the pod after a hard wall-clock limit, even if setup hangs |
| Tokens pasted into the template | Runpod account secrets `github_token` and `HF_TOKEN` |

## One-time setup

1. `brew install runpod/runpodctl/runpodctl`, then `runpodctl doctor`. It asks for your
   API key and registers your SSH key.
2. Add Runpod account secrets (console → Secrets):
   - `github_token`: a fine-grained PAT with Contents read/write on the repos you use.
   - `HF_TOKEN`: your Hugging Face token.
3. Add registry credentials so Runpod can pull this private image (console → Settings →
   Container Registry Auth). Use username `vmenon04` and a classic PAT with
   `read:packages`. Then `export POD_REGISTRY_AUTH_ID=<id from runpodctl registry list>`.
4. Put `pod` on your PATH: `ln -s ~/GitRepositories/runpod-base/pod ~/.local/bin/pod`

## Use

Run these from inside a project repo whose branch is pushed:

```bash
pod gpus                                   # 24-48 GB GPUs in stock, cheapest first
pod up --max-hours 2                       # interactive box; shows the price and asks first
pod up --cmd "python src/train.py" \
       --on-exit "git add results && git commit -m results && git push" \
       --max-hours 3                       # batch job; the pod removes itself after
pod ls; pod logs ID; pod attach ID; pod ssh ID
pod pull ID results ./results              # relative paths are relative to the repo on the pod
pod rm ID
```

**What happens after the job:**
- With no volume (`--volume 0`, the default), the default is `remove`. Stopping would wipe the container disk anyway.
- With `--volume N`, the default is `stop`. The volume keeps billing while the pod is stopped.
- If `ON_EXIT_CMD` fails, a pending `remove` becomes `stop`, so results aren't lost.
- To cancel a pending stop or remove, run `touch ~/.keep-alive` on the pod within `AUTO_STOP_GRACE` seconds (default 120).

## Pod environment variables

The full list is at the top of `post_start.sh`:
- `GIT_REPO_URL`, `GIT_REF`, `GITHUB_TOKEN`, `HF_TOKEN`
- `GIT_USER_NAME`, `GIT_USER_EMAIL`
- `RUN_CMD`, `ON_EXIT_CMD`
- `AUTO_STOP` (`stop` | `remove` | `none`), `AUTO_STOP_GRACE`
- `MAX_HOURS`
- `ENV_*`, which is written to `<repo>/.env`

## Layout on the pod
- **Repo:** `/workspace/<repo>` if there is a volume, otherwise `/root/<repo>`.
- **Virtualenv:** `/root/.venvs/<repo>`, on container disk. Already activated in SSH sessions.
- **Model cache:** `HF_HOME` sits next to the repo.
- **Logs:**
  - bootstrap: `/var/log/pod-bootstrap.log`
  - job: `<repo>/logs/job-*.log`
  - watchdog: `/var/log/pod-watchdog.log`

## Not yet verified on a live pod
- Self-stop expects the pod-scoped `RUNPOD_API_KEY` that Runpod injects. If it's missing, `pod-stop` fails and `MAX_HOURS` can't fire. Set a `RUNPOD_API_KEY` secret as a fallback.
- First-boot time for `uv sync` on a vLLM project (several GB of wheels).
