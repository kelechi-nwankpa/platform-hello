# syntax=docker/dockerfile:1.7
# ─────────────────────────────────────────────────────────────────────
# Multi-stage build for platform-hello
# Stage 1 (builder): Node 22 with npm — install + compile TS
# Stage 2 (runtime): distroless nodejs22 — no shell, no libc,
#                    non-root user. Small attack surface.
# ─────────────────────────────────────────────────────────────────────

# ---- Stage 1: build ----
FROM node:22-slim AS builder

WORKDIR /app

# Install deps first (cached layer if package files unchanged).
# npm ci installs EXACTLY the lockfile — the same tree CI tested and
# Trivy scans. (npm install would re-resolve ranges at build time.)
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --ignore-scripts && \
    cp -r node_modules /app/node_modules_prod && \
    npm ci --ignore-scripts

# Copy source + compile
COPY tsconfig.json ./
COPY src ./src
RUN npx tsc

# ---- Stage 2: runtime ----
# distroless nodejs22 on Debian 13, :nonroot — no shell, runs as UID 65532
#
# Debian 13, not 12 (changed 2026-12-15): the Debian 12 image carried
# 8 HIGH/CRITICAL findings (7 in libssl3, 1 in libc6) whose fixes Google's
# build had not picked up; the 7 were being ignored in .trivyignore. The
# Debian 13 image scans clean, so nothing has to be ignored. Same
# choice as the platform template (ADR-0031).
#
# Pinned to digest for two reasons:
#   1. Reproducibility — the same code always builds the same image
#   2. Defeat GitHub Actions buildx cache — pulling by digest guarantees
#      a fresh base image, which matters for security patches
# Dependabot (.github/dependabot.yml) opens a pull request when Google
# publishes a new :nonroot build. To check by hand:
#   docker buildx imagetools inspect gcr.io/distroless/nodejs22-debian13:nonroot
# Last rotated: 2026-12-15
FROM gcr.io/distroless/nodejs22-debian13:nonroot@sha256:985b7a195968208e02e7af9713e0941b395b71a0cc861f218991076a73a28533

WORKDIR /app

# Copy prod deps only (not dev)
COPY --from=builder --chown=nonroot:nonroot /app/node_modules_prod ./node_modules
COPY --from=builder --chown=nonroot:nonroot /app/dist ./dist
COPY --from=builder --chown=nonroot:nonroot /app/package.json ./

# Distroless nodejs images use `node` as ENTRYPOINT. Just pass the script.
CMD ["dist/index.js"]

EXPOSE 3000

# Kubernetes labels (OCI standard)
LABEL org.opencontainers.image.title="platform-hello" \
      org.opencontainers.image.description="The IDP's first golden path service — proves the observability triangle works with real service data" \
      org.opencontainers.image.source="https://github.com/kelechi-nwankpa/platform-hello"
