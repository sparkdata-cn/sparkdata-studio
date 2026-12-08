# syntax=docker/dockerfile:1

# 阶段 1：构建 Flutter Web 静态前端
FROM ghcr.io/cirruslabs/flutter:stable AS web-builder
WORKDIR /workspace/apps/flutter
COPY apps/flutter/pubspec.yaml apps/flutter/pubspec.lock* ./
RUN flutter pub get
COPY apps/flutter/ ./
RUN flutter build web --release --no-web-resources-cdn

# 阶段 2：编译 Rust 本地服务引擎（需 Rust 1.88+ 以支持 let_chains 等稳定语法）
FROM rust:1-slim-bookworm AS rust-builder
RUN apt-get update && apt-get install -y --no-install-recommends \
    pkg-config libssl-dev ca-certificates \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /workspace
COPY Cargo.toml Cargo.lock ./
COPY crates/ ./crates/
COPY resources/ ./resources/
COPY apps/flutter/assets/fonts/ ./apps/flutter/assets/fonts/
RUN cargo build --release --bin sparkdata-studio

# 阶段 3：最小化运行镜像（内置 python3 以支撑隔离策略 AST 沙箱）
FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates libssl3 curl python3 \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 10001 studio

WORKDIR /app
COPY --from=rust-builder /workspace/target/release/sparkdata-studio /usr/local/bin/sparkdata-studio
COPY --from=web-builder /workspace/apps/flutter/build/web /app/web
COPY resources/ /app/resources/

ENV SPARKDATA_STUDIO_HOME=/data \
    APP_WEB_ROOT=/app/web \
    SPARKDATA_ALLOW_CONTAINER_BIND=1 \
    SPARKDATA_BASE_URL=https://spark-data.cn \
    SPARKDATA_MEMORY_MODE=fts5

RUN mkdir -p /data && chown -R studio:studio /app /data
USER studio
EXPOSE 8787

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8787/api/v1/status || exit 1

ENTRYPOINT ["sparkdata-studio", "serve", "--bind", "0.0.0.0:8787"]
