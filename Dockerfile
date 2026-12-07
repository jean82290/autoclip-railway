# AutoClip on Railway
#
# Builds a pinned AutoClip release from source and runs the whole stack in one
# service: the web app and API (FastAPI), the job queue (Celery worker and
# beat), a private Valkey broker, and a password-protected front door (Caddy).
# Everything AutoClip writes lives on one Railway volume at /data.
#
# To upgrade AutoClip: change AUTOCLIP_VERSION and AUTOCLIP_COMMIT below to a
# newer release tag and its commit, then redeploy. The build stops with a clear
# message if the new release moved something this template relies on.

ARG AUTOCLIP_VERSION=v1.7.0
ARG AUTOCLIP_COMMIT=f06bbed4ceacb697f8f6975b2e73e0e986f63960
ARG CADDY_VERSION=2.11.7
ARG CADDY_SHA512=a7a433a1b133efc3c8d10eb0b99d52a24b5ef5c322dc77f5282182b1c0402139ab83f3a99f0c52409df77d20123fb0b523edad8a66d8f5e49136197bf61ef0e7

# ---------------------------------------------------------------------------
# fetch: download the pinned source and Caddy, then clean the source tree.
# ---------------------------------------------------------------------------
FROM debian:trixie-slim AS fetch
ARG AUTOCLIP_VERSION
ARG AUTOCLIP_COMMIT
ARG CADDY_VERSION
ARG CADDY_SHA512
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /fetch

# The archive is addressed by commit, so it cannot change under the same name.
RUN set -eu; \
    curl -fsSL --retry 3 -o source.tar.gz \
      "https://codeload.github.com/zhouxiaoka/autoclip/tar.gz/${AUTOCLIP_COMMIT}"; \
    mkdir /src; \
    tar -xzf source.tar.gz -C /src --strip-components=1; \
    rm source.tar.gz; \
    grep -q "^__version__ = \"${AUTOCLIP_VERSION#v}\"" /src/backend/__init__.py \
      || { echo "AUTOCLIP_COMMIT is not release ${AUTOCLIP_VERSION}" >&2; exit 1; }

COPY scripts/prepare-source.sh /fetch/prepare-source.sh
COPY assets/example-cover.jpg /fetch/example-cover.jpg
RUN sh /fetch/prepare-source.sh /src /fetch/example-cover.jpg

RUN set -eu; \
    asset="caddy_${CADDY_VERSION}_linux_amd64.tar.gz"; \
    curl -fsSL --retry 3 -o "${asset}" \
      "https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}/${asset}"; \
    echo "${CADDY_SHA512}  ${asset}" | sha512sum -c -; \
    tar -xzf "${asset}" caddy LICENSE; \
    install -m 0755 caddy /caddy; \
    cp LICENSE /CADDY-LICENSE

# ---------------------------------------------------------------------------
# frontend: the React web app, built the way upstream's Dockerfile builds it.
# ---------------------------------------------------------------------------
FROM node:18-slim AS frontend
RUN apt-get update \
    && apt-get install -y --no-install-recommends python3 make g++ \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app/frontend
COPY --from=fetch /src/frontend/package.json /src/frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY --from=fetch /src/frontend/ ./
# Files outside frontend/ that the web build imports.
COPY --from=fetch /src/src-tauri/tauri.conf.json /app/src-tauri/tauri.conf.json
COPY --from=fetch /src/backend/presets/provider_presets.json /src/backend/presets/provider_quality.json /app/backend/presets/
COPY --from=fetch /src/backend/assets/example/cover.jpg /app/backend/assets/example/cover.jpg
COPY --from=fetch /src/backend/core/event_catalog.json /src/backend/core/failure_messages.json /app/backend/core/
RUN npm run build && test -f dist/index.html

# ---------------------------------------------------------------------------
# python: backend dependencies, pinned by upstream's requirements.txt.
# ---------------------------------------------------------------------------
FROM python:3.11-slim-trixie AS python
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential \
    && rm -rf /var/lib/apt/lists/*
COPY --from=fetch /src/requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir -r /tmp/requirements.txt \
    && python -c "import fastapi, celery, redis, yt_dlp, openai"

# ---------------------------------------------------------------------------
# runtime
# ---------------------------------------------------------------------------
FROM python:3.11-slim-trixie
ARG AUTOCLIP_VERSION

# ffmpeg: cutting and rendering. valkey-server: the job queue's broker, on
# 127.0.0.1 only. tini: a real init as PID 1. curl: health probes.
RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg valkey-server tini curl \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 10001 --no-create-home --home-dir /data/.home --shell /usr/sbin/nologin autoclip \
    && mkdir -p /data /app /opt/railway /usr/share/doc/caddy /usr/share/doc/autoclip-railway

COPY --from=python /usr/local/lib/python3.11/site-packages /usr/local/lib/python3.11/site-packages
COPY --from=python /usr/local/bin /usr/local/bin

COPY --from=fetch /src/backend /app/backend
COPY --from=fetch /src/scripts /app/scripts
COPY --from=fetch /src/scripts/ops/init_database.py /app/init_database.py
COPY --from=fetch /src/LICENSE /usr/share/doc/autoclip-railway/AutoClip-LICENSE
COPY --from=frontend /app/frontend/dist /app/frontend/dist

# AutoClip writes next to its code (./data, ./uploads, ./logs). Point those at
# the volume so nothing is lost on redeploy and /app can stay read-only.
RUN ln -s /data/autoclip /app/data \
    && ln -s /data/autoclip/uploads /app/uploads \
    && ln -s /data/autoclip/logs /app/logs \
    && python -m compileall -q /app/backend

COPY --from=fetch /caddy /usr/local/bin/caddy
COPY --from=fetch /CADDY-LICENSE /usr/share/doc/caddy/LICENSE
COPY NOTICE /usr/share/doc/autoclip-railway/NOTICE
COPY Caddyfile entrypoint.sh /opt/railway/
RUN chmod 0755 /opt/railway/entrypoint.sh

LABEL org.opencontainers.image.title="AutoClip for Railway" \
      org.opencontainers.image.description="AutoClip, the open-source OpusClip alternative: password-protected web app and API, packaged for Railway" \
      org.opencontainers.image.source="https://github.com/jean82290/autoclip-railway" \
      org.opencontainers.image.licenses="MIT"

ENV PORT=8080 \
    AUTOCLIP_VERSION=${AUTOCLIP_VERSION} \
    AUTOCLIP_RAILWAY_DATA=/data \
    PYTHONPATH=/app \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

WORKDIR /app
EXPOSE 8080
ENTRYPOINT ["/usr/bin/tini", "--", "/opt/railway/entrypoint.sh"]
