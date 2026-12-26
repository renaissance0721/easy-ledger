FROM dart:stable AS build

WORKDIR /app
COPY packages/dart_sdk ./packages/dart_sdk
COPY server ./server

WORKDIR /app/server
RUN dart pub get --offline || dart pub get
RUN dart build cli -t bin/server.dart -o /app/out

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-0 ca-certificates curl tzdata && rm -rf /var/lib/apt/lists/*
WORKDIR /srv/easy-ledger
COPY --from=build /app/out/bundle /srv/easy-ledger
VOLUME ["/data"]
ENV TZ=Asia/Shanghai
ENV EASY_LEDGER_HOST=0.0.0.0
ENV EASY_LEDGER_PORT=8787
ENV EASY_LEDGER_DATA_DIR=/data
ENV EASY_LEDGER_SCHEDULER_MINUTES=15
EXPOSE 8787
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD curl -fsS http://127.0.0.1:8787/health || exit 1
ENTRYPOINT ["/srv/easy-ledger/bin/server"]
