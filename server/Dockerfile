# Transfuse Server: Go DVR + ffmpeg + Comskip (+ rclone for cloud storage targets).
#
#   docker build -t transfuse-server server/
#   docker run -p 8000:8000 -v ./recordings:/recordings -v ./data:/data -e PASSWORD=… transfuse-server
#   docker run -p 8090:8090 -v ./keys:/keys -e APNS_KEY=/keys/AuthKey_X.p8 … transfuse-server push-relay

# --- Server binary (pure Go, static: wireguard-go and gVisor need no cgo) ---
FROM golang:1.26-trixie AS server
# The push relay servers use by default (official builds: --build-arg PUSH_RELAY_URL=https://…/send).
ARG PUSH_RELAY_URL=""
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 go build -trimpath \
    -ldflags="-s -w -X github.com/Zedtel-Software/transfuse/server/internal/push.OfficialRelay=${PUSH_RELAY_URL}" \
    -o /out/transfuse-server ./cmd/transfuse-server

# --- Comskip (GPL-2.0, built from source; run as a separate program) ---
FROM debian:trixie-slim AS comskip
ARG COMSKIP_REPO=https://github.com/erikkaashoek/Comskip
ARG COMSKIP_REF=a140b6ac8bc8f596729e9052819affc779c3b377
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git build-essential autoconf automake libtool pkg-config \
      libargtable2-dev libavformat-dev libavcodec-dev libavutil-dev libswscale-dev \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /build
RUN git init -q comskip && cd comskip \
    && git fetch -q --depth 1 "$COMSKIP_REPO" "$COMSKIP_REF" && git checkout -q FETCH_HEAD \
    && ./autogen.sh && ./configure --disable-gui \
    && make -j"$(nproc)" && install -m 0755 comskip /out-comskip

# --- Runtime ---
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates tzdata ffmpeg libargtable2-0 rclone \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 1000 transfuse && useradd --uid 1000 --gid 1000 --no-create-home --shell /usr/sbin/nologin transfuse \
    && mkdir -p /recordings /data && chown transfuse:transfuse /recordings /data
COPY --from=comskip /out-comskip /usr/local/bin/comskip
COPY --from=server /out/transfuse-server /usr/local/bin/transfuse-server

ENV PORT=8000 \
    RECORDINGS_DIR=/recordings \
    DATA_DIR=/data \
    COMMERCIAL_DETECTION=true \
    RCLONE_CONFIG=/data/rclone.conf \
    TZ=America/Toronto
VOLUME ["/recordings", "/data"]
EXPOSE 8000 8443
USER transfuse
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s CMD ["transfuse-server", "healthcheck"]
ENTRYPOINT ["transfuse-server"]
