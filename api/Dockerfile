FROM ghcr.io/astral-sh/uv:0.13.12-python3.13-trixie-slim@sha256:71415039adbf7e27f8a6afcbe1905f20d564858e3e24eadaf83e2f9873e5f884 AS builder
ENV UV_COMPILE_BYTECODE=1
WORKDIR /app
COPY uv.lock pyproject.toml ./
RUN uv sync --locked --no-dev --no-cache --no-install-project
COPY src/ ./src/
COPY alembic.ini ./
RUN uv sync --locked --no-dev --no-cache

# The DB-IP country database is fetched at build time. A failed download leaves the
# directory empty, and the API then runs without country lookups.
FROM curlimages/curl:8.23.0@sha256:3fb7e13e5d179a845c97d78204f3f1064d1907037f26a3ebf91710571151fd93 AS geo
USER root
# Unused by the script, but a new value per deploy misses the layer cache, so each deploy
# fetches the current file. Unset in a local build, which then caches as before.
ARG RAILWAY_GIT_COMMIT_SHA
RUN mkdir /geo && sh -c ' \
    year=$(date +%Y); month=$(date +%m); \
    prev_month=$((10#$month - 1)); prev_year=$year; \
    if [ "$prev_month" -eq 0 ]; then prev_month=12; prev_year=$((year - 1)); fi; \
    prev=$(printf "%04d-%02d" "$prev_year" "$prev_month"); \
    for stamp in "$year-$month" "$prev"; do \
        if curl -fsSL --retry 2 -o /tmp/db.mmdb.gz "https://download.db-ip.com/free/dbip-country-lite-$stamp.mmdb.gz" \
            && gunzip -c /tmp/db.mmdb.gz > /geo/dbip-country-lite.mmdb; then exit 0; fi; \
        rm -f /geo/dbip-country-lite.mmdb; \
    done; \
    echo "DB-IP download failed; building without a country database" >&2; exit 0'

# Local runs and CI borrow this stage's ffmpeg without building the app
# (scripts/media-tools.sh). The build fails on any major but 7, so a new base image
# never moves production to another ffmpeg unnoticed.
FROM python:3.13-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7 AS media
RUN apt-get update && apt-get install -y --no-install-recommends tini ffmpeg \
    && rm -rf /var/lib/apt/lists/* \
    && ffmpeg -version | grep -q '^ffmpeg version 7\.' \
    && useradd --uid 1000 --create-home appuser
WORKDIR /app

FROM media
COPY --from=builder /app/.venv .venv
COPY --from=builder /app/src ./src
COPY --from=builder /app/alembic.ini ./
COPY --from=geo /geo ./geo
ENV PATH="/app/.venv/bin:$PATH" PYTHONUNBUFFERED=1
USER appuser
EXPOSE 8000
ENTRYPOINT ["tini", "--"]
CMD ["sh", "-c", "exec uvicorn crosstune.main:app --host 0.0.0.0 --port ${PORT:-8000} --no-access-log"]
