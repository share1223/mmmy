#!/bin/sh
set -eu

PORT="${PORT:-3000}"
WS_PATH="${WS_PATH:-/ws}"

if [ -z "${UUID:-}" ]; then
  echo "ERROR: UUID environment variable is not set." >&2
  echo "Set UUID (and ideally a random WS_PATH) in Koyeb > Environment Variables." >&2
  exit 1
fi

# --- Xray 配置：VLESS over XHTTP，仅监听回环 ---
# TLS 由 Koyeb 边缘在 *.koyeb.app 域名处终止，容器内只讲普通 HTTP。
# XHTTP packet-up 走普通 HTTP 请求，无 WebSocket 升级，
# 能穿过 Koyeb 的边缘代理而不被 101 握手卡住。
cat > /tmp/xray.json <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "listen": "127.0.0.1",
      "port": 10000,
      "protocol": "vless",
      "settings": {
        "clients": [ { "id": "${UUID}" } ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "xhttp",
        "xhttpSettings": { "path": "${WS_PATH}", "mode": "packet-up" }
      }
    }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "direct" },
    { "protocol": "blackhole", "tag": "block" }
  ]
}
EOF

# --- nginx：公网入口 ---
# 容器以非 root 或受限 root 身份运行，所有可写路径必须放 /tmp。
# 拼出监听端口列表：$PORT 必听，另补 3000/8000/8080 兜底，
# 但要先去重——否则 nginx -t 会报 duplicate listen options 直接挂掉。
LISTEN=""
add_port() {
  case " $LISTEN " in
    *" $1 "*) ;;
    *) LISTEN="$LISTEN $1" ;;
  esac
}
add_port "${PORT}"
add_port 3000
add_port 8000
add_port 8080

LISTEN_BLOCK=""
for p in $LISTEN; do
  LISTEN_BLOCK="${LISTEN_BLOCK}    listen 0.0.0.0:${p};
"
done
echo "Will listen on ports:${LISTEN}"

cat > /tmp/nginx.conf <<EOF
user root;
worker_processes 1;
pid /tmp/nginx.pid;
error_log /dev/stderr warn;

events { worker_connections 1024; }

http {
  access_log off;
  client_max_body_size 64m;
  client_body_temp_path /tmp/client_body;
  proxy_temp_path /tmp/proxy;
  fastcgi_temp_path /tmp/fastcgi;
  uwsgi_temp_path /tmp/uwsgi;
  scgi_temp_path /tmp/scgi;

  server {
${LISTEN_BLOCK}    server_name _;

    # XHTTP 请求走秘密路径
    location ${WS_PATH} {
      proxy_pass http://127.0.0.1:10000;
      proxy_http_version 1.1;
      proxy_set_header Host \$host;
      proxy_set_header X-Real-IP \$remote_addr;
      proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto \$scheme;
      proxy_buffering off;
      proxy_request_buffering off;
      proxy_read_timeout 86400s;
      proxy_send_timeout 86400s;
    }

    # 其余请求回落到静态页，兼作平台健康检查
    location / {
      root /var/www/html;
      index index.html;
      try_files \$uri \$uri/ =404;
    }
  }
}
EOF

mkdir -p /tmp/client_body /tmp/proxy /tmp/fastcgi /tmp/uwsgi /tmp/scgi

/usr/local/bin/xray run -test -c /tmp/xray.json
nginx -t -c /tmp/nginx.conf -e /dev/stderr

/usr/local/bin/xray run -c /tmp/xray.json &
XRAY_PID=$!

nginx -c /tmp/nginx.conf -e /dev/stderr -g 'daemon off;' &
NGINX_PID=$!

trap 'kill ${XRAY_PID} ${NGINX_PID} 2>/dev/null || true; exit 0' TERM INT

echo "Listening on 0.0.0.0:${PORT}, XHTTP path ${WS_PATH}"

# 任一进程退出则整体退出，让平台重启，避免留下"静态页正常但代理已死"的假活
while kill -0 "${XRAY_PID}" 2>/dev/null && kill -0 "${NGINX_PID}" 2>/dev/null; do
  sleep 5
done

echo "ERROR: xray or nginx exited; shutting down." >&2
kill "${XRAY_PID}" "${NGINX_PID}" 2>/dev/null || true
exit 1
