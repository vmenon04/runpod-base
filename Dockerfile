# Generic research pod image: Runpod's PyTorch base (keeps its SSH, web terminal and
# Jupyter startup) plus tools, and a /post_start.sh hook that clones a repo, builds the
# project's own environment with uv, and optionally runs a job that stops the pod after.
#
# No project dependencies are baked in: each project pins its own (pyproject + uv.lock,
# or requirements.txt), so one image serves every repo and never drifts from them.
# Runpod hosts are x86_64.
ARG UV_VERSION=0.14.0
FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv

# CUDA 13 base: current PyPI torch wheels bundle CUDA 13, so hosts need a driver that supports it.
FROM runpod/pytorch:1.0.7-cu1300-torch291-ubuntu2404@sha256:e855789ff7e4b1ad76698171b1974a99a5c48c5b3e80a908976987938b090992

ARG RUNPODCTL_VERSION=3.2.0
ARG RUNPODCTL_SHA256=0e309c582d0434708dbbff4222849de278949646ac71b33e2b32975727d51604

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV PYTHONUNBUFFERED=1 \
    UV_LINK_MODE=copy \
    UV_CACHE_DIR=/root/.cache/uv \
    HF_HUB_ENABLE_HF_TRANSFER=1

RUN apt-get update && apt-get install -y --no-install-recommends \
        tmux htop nvtop rsync git-lfs jq less \
    && rm -rf /var/lib/apt/lists/*

COPY --from=uv /uv /uvx /usr/local/bin/

# runpodctl lets a pod stop itself when its job ends (pods get a pod-scoped API key).
RUN curl -fsSL -o /usr/local/bin/runpodctl \
        "https://github.com/runpod/runpodctl/releases/download/v${RUNPODCTL_VERSION}/runpodctl-linux-amd64" \
    && echo "${RUNPODCTL_SHA256}  /usr/local/bin/runpodctl" | sha256sum -c - \
    && chmod +x /usr/local/bin/runpodctl

COPY image/bin/ /usr/local/bin/
COPY image/post_start.sh /post_start.sh
RUN chmod +x /usr/local/bin/pod-* /post_start.sh \
    && bash -n /post_start.sh /usr/local/bin/pod-job /usr/local/bin/pod-stop \
    && uv --version && runpodctl version && tmux -V \
    && grep -q post_start.sh /start.sh   # the base must still call our hook
# No CMD/ENTRYPOINT: the base image's /start.sh runs sshd, Jupyter, then /post_start.sh.
