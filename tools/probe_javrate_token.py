#!/usr/bin/env python3
"""探 javrate(鉴黄师) 取流链：签名 URL 的 TTL 到底多长，过期后分片是不是 403。"""
import re, sys, json, time, base64
import cloudscraper

SITE = "https://www.javrate.com"
DETAIL = "https://www.javrate.com/movie/detail/5d722131-a661-447f-b63f-c6dff8872636.html"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36"
H = {"User-Agent": UA, "Referer": SITE + "/", "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"}

s = cloudscraper.create_scraper(browser={"browser": "chrome", "platform": "windows", "mobile": False})

def get(url, **kw):
    t0 = time.time()
    r = s.get(url, headers={**H, **kw.pop("headers", {})}, timeout=30, **kw)
    dt = int((time.time() - t0) * 1000)
    print(f"  GET {url[:90]:<90} {r.status_code} {len(r.content)}B {dt}ms")
    return r

print("[1] 详情页")
r = get(DETAIL)
if r.status_code != 200:
    print("详情失败", r.status_code); sys.exit(1)
html = r.text
m = re.search(r'<iframe[^>]+id="v2-player"[^>]+src="([^"]+)"', html) or re.search(r'"embedUrl":\s*"([^"]+)"', html)
if not m:
    print("找不到播放页地址"); sys.exit(1)
player = m.group(1).replace("\\/", "/").replace("&amp;", "&")
if player.startswith("/"):
    player = SITE + player
print("[2] 播放页", player[:120])
r2 = get(player)
ph = r2.text
sm = (re.search(r"initialSignedUrl:\s*'([^']+)'", ph)
      or re.search(r"signedUrl:\s*'([^']+)'", ph)
      or re.search(r"https?://[^\s\"'<>]+\.m3u8\?[^\s\"'<>]*token=[^\s\"'<>]*", ph))
if not sm:
    print("找不到签名地址"); sys.exit(1)
src = sm.group(1) if sm.lastindex else sm.group(0)
src = src.replace("\\/", "/").replace("&amp;", "&")
print("[3] 签名地址 host=", src.split("/")[2], "len=", len(src))

q = src.split("?", 1)[1] if "?" in src else ""
params = dict(p.split("=", 1) for p in q.split("&") if "=" in p)
print("    查询参数 keys:", list(params.keys()))
now = int(time.time())
for k in ("expires", "e", "exp", "expire"):
    if k in params:
        try:
            v = int(params[k])
            print(f"    {k}={v}  now={now}  TTL={v-now}s")
        except ValueError:
            print(f"    {k}={params[k]}")
tp = params.get("token_path", "")
if tp:
    try:
        raw = base64.urlsafe_b64decode(tp + "=" * (-len(tp) % 4))
        print("    token_path 解开:", raw[:300])
    except Exception as e:
        print("    token_path 解不开:", e)
print("    完整查询串:", q[:400])

print("[4] master")
r3 = get(src)
if r3.status_code != 200:
    print("master 失败"); sys.exit(1)
lines = [l.strip() for l in r3.text.splitlines() if l.strip()]
variants = []
for i, l in enumerate(lines):
    if l.startswith("#EXT-X-STREAM-INF"):
        bw = int((re.search(r"BANDWIDTH=(\d+)", l) or [0, 0])[1])
        j = i + 1
        while j < len(lines) and lines[j].startswith("#"):
            j += 1
        if j < len(lines):
            variants.append((bw, lines[j]))
print("    变体:", [v[1][:60] for v in variants][:4])
if not variants:
    print("    不是 master，直接是 media"); seg_lines = [l for l in lines if not l.startswith("#")]
else:
    best = max(variants, key=lambda x: x[0])
    base = src.rsplit("/", 1)[0] + "/"
    vurl = best[1] if best[1].startswith("http") else base + best[1]
    if "?" not in vurl and q:
        vurl += "?" + q
    print("[5] 变体(带token)", vurl[:110])
    r4 = get(vurl)
    if r4.status_code != 200:
        print("    变体失败"); sys.exit(1)
    seg_lines = [l.strip() for l in r4.text.splitlines() if l.strip() and not l.startswith("#")]
    base = vurl.rsplit("/", 1)[0] + "/"
    src = vurl

if not seg_lines:
    print("没分片"); sys.exit(1)
seg = seg_lines[0]
segurl = seg if seg.startswith("http") else base + seg
print("[6] 分片（不带 token）", segurl[-70:])
r5 = get(segurl)
segurl2 = segurl + ("&" if "?" in segurl else "?") + q
print("[6b] 分片（继承父级 token）", segurl2[-90:])
r6 = get(segurl2)
ok_ttl = None
if r6.status_code == 200:
    print("    >>> 带 token 可播，content-type:", r6.headers.get("content-type"), "字节:", len(r6.content))
    print("[7] 等 45 秒后重取同一分片（验 TTL）")
    time.sleep(45)
    r7 = get(segurl2)
    print("    45s 后:", r7.status_code, len(r7.content), "B")
    if r7.status_code == 200:
        print("[8] 再等 90 秒（累计 135s）")
        time.sleep(90)
        r8 = get(segurl2)
        print("    135s 后:", r8.status_code, len(r8.content), "B")
