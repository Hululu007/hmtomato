#!/usr/bin/env bash
# 部署鉴权 CF 线路。凭证只经环境变量临时注入，不落盘：
#   CLOUDFLARE_API_TOKEN=... CLOUDFLARE_ACCOUNT_ID=... ./deploy.sh
# token 需权限：Workers Scripts edit + Workers Routes edit + DNS edit（ystv.top）。
set -euo pipefail
cd "$(dirname "$0")"
: "${CLOUDFLARE_API_TOKEN:?需要 CLOUDFLARE_API_TOKEN}"
: "${CLOUDFLARE_ACCOUNT_ID:?需要 CLOUDFLARE_ACCOUNT_ID}"
npx --yes wrangler@4 deploy
echo "验活：curl https://hmhmauth.ystv.top/feed.txt"
curl -fsS https://hmhmauth.ystv.top/feed.txt
