FROM alpine:3.20

# cloudflared is NOT baked in: it adds ~39MB to the image and the
# platform uploads the whole image on every deploy. entrypoint.sh
# downloads it at startup only when TUNNEL_TOKEN is set.
RUN apk add --no-cache ca-certificates curl unzip nginx \
    && curl -fsSL -o /tmp/xray.zip \
       https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-64.zip \
    && unzip -o /tmp/xray.zip -d /usr/local/bin xray \
    && chmod +x /usr/local/bin/xray \
    && rm -f /tmp/xray.zip \
    && mkdir -p /run/nginx /var/www/html

# NexaCloud 只把环境变量以 --build-arg 的形式注入，且只会注入
# Dockerfile 里用 ARG 声明过的名字。这里显式声明并转为 ENV，
# 让 entrypoint.sh 在运行时能读到 UUID / WS_PATH。
ARG UUID=""
ARG WS_PATH="/ws"
ARG TUNNEL_TOKEN=""
ENV UUID=${UUID} \
    WS_PATH=${WS_PATH} \
    TUNNEL_TOKEN=${TUNNEL_TOKEN}

COPY index.html /var/www/html/index.html
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

# NexaCloud injects $PORT; 8080 is only a local default.
ENV PORT=8080
EXPOSE 8080

# 构建期自检：没有 UUID 就在构建时失败，而不是运行时无限重启
RUN if [ -z "${UUID}" ]; then echo "ERROR: UUID build-arg is empty"; exit 1; fi \
    && echo "build ok: WS_PATH=${WS_PATH}"

CMD ["/entrypoint.sh"]
