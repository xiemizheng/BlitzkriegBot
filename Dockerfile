# BlitzkriegBot — source build (multi-stage)
# Build:  docker build -t blitzkriegbot .
# Run:    docker compose up -d        (see docker-compose.yml)
# Panel:  http://127.0.0.1:51888/panel
#         First boot auto-generates panel credentials into /app/.env
#         (mount ./.env in compose so they survive container rebuilds).

# ---------- Stage 1: Vue panel ----------
FROM node:24-bookworm-slim AS webui
WORKDIR /build/webui
COPY ui/webapp/webui/package.json ui/webapp/webui/package-lock.json ./
RUN npm ci
COPY ui/webapp/webui/ ./
RUN npm run build

# ---------- Stage 2: Rust binaries ----------
FROM rust:1-bookworm AS builder
WORKDIR /build
COPY . .
# Low-memory hosts: docker build --build-arg CARGO_BUILD_JOBS=2 .
ARG CARGO_BUILD_JOBS=default
ENV CARGO_BUILD_JOBS=${CARGO_BUILD_JOBS}
RUN cargo build --release --locked \
      -p blitzkrieg-launcher \
      -p blitzkrieg-ui-panel \
      -p polymarket-extension \
      -p blitzkrieg-strategy-miner

# ---------- Stage 3: runtime ----------
FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
# Keep the repo layout: the panel probes ui/webapp/webui/dist relative
# to the working directory / binary location.
COPY --from=builder /build/target/release/blitzkrieg /app/target/release/blitzkrieg
COPY --from=builder /build/target/release/blitzkrieg-core /app/target/release/blitzkrieg-core
# Strategy miner plugin binary — the panel's evolution page probes for it
# next to the panel binary (target/release/blitzkrieg-strategy-miner);
# without it one-click mining reports "binary not found".
COPY --from=builder /build/target/release/blitzkrieg-strategy-miner /app/target/release/blitzkrieg-strategy-miner
COPY --from=webui /build/webui/dist /app/ui/webapp/webui/dist
# Second copy in the release-archive shape (<bin>/../webui) the panel
# probes first — belt and braces if the layout ever changes.
COPY --from=webui /build/webui/dist /app/target/webui
# Lua strategy packages + configs live in user_layer/ — the core scans
# user_layer/strategies_lua at startup; without this the strategy list
# is empty.
COPY user_layer /app/user_layer
COPY .env.example /app/.env.example
# data/ holds sqlite, logs, archives, ledger — mount a volume here.
VOLUME ["/app/data"]
EXPOSE 51888
ENV BLITZKRIEG_PANEL_ADDR=0.0.0.0:51888
# Dry (simulated) mode by default. For live: --mode live plus
# credentials in .env — read docs/ first, and mind venue geoblocking.
CMD ["./target/release/blitzkrieg", "run", "--mode", "dry"]
