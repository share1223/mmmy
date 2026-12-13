# syntax=docker/dockerfile:1
# Hostless.cloud 专用镜像：Alpine + Xray-core（VLESS + XHTTP packet-up）
#
# Hostless 免费档特性（2026-12 核实）：
#   · 不绑卡、永不休眠、无冷启动、无执行超时   ← 关键，不需要额外保活
#   · 0.3 vCPU / 512 MiB RAM / 512 MiB 存储（账号级共享池）
#   · 自动分配 *.hostless.app 子域名 + 免费 TLS
#   · 从 Git 仓库 + Dockerfile 部署
#
# 说明：
#   1. Hostless 注入监听端口到 $PORT，容器必须监听它
#   2. TLS 由 Hostless 边缘终止，容器内只说普通 HTTP
#   3. 环境变量在 Hostless 控制台设置，运行时直接可读，无需 ARG 转换
FROM alpine:3.20

RUN apk add --no-cache ca-certificates curl unzip nginx \
    && curl -fsSL -o /tmp/xray.zip \
       https://github.com/XTLS/Xray-core/releases/latest/download/Xray-linux-64.zip \
    && unzip -o /tmp/xray.zip -d /usr/local/bin xray \
    && chmod +x /usr/local/bin/xray \
    && rm -f /tmp/xray.zip \
    && mkdir -p /run/nginx /var/www/html

COPY index.html /var/www/html/index.html
COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

ENV PORT=3000
EXPOSE 3000

# UUID 在运行时由 Hostless 注入，entrypoint.sh 负责校验并 fail fast
CMD ["/entrypoint.sh"]
