package com.github.catvod.spider;

import android.content.Context;
import com.github.catvod.crawler.Spider;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.json.JSONArray;
import org.json.JSONObject;

/**
 * Builtin Jable (zakatv.jar). 2026-12-08 round-2 sync with the py/Haikuo
 * spiders: full titles, actress name dedupe, cover multi-fallback with
 * @Referer, flat first-level categories, chinese-subtitle direct path,
 * folder semantics for the 12.68 shell drill, real category labels and
 * diagnostic empty states. Mirror-host resolution, local proxy and the
 * gate integration of the original class are kept as-is.
 */
public class ZakaJableAmns extends Spider {
    private static final String NAV_SITE = "Jable";
    private static final long PAGE_TTL = 10800000;
    private static final String[] HOSTS = {ZakaSec.s(84)};
    // Fallback classes when the live /categories/ index cannot be read.
    // No folder entries: every row is a real first-level category whose
    // type_id is its direct path (the old "影片主题/标签库" folder rows
    // are gone; real categories are flattened in homeContent).
    private static final String[][] CLASSES = {
        {"🔥新片优先", "/latest-updates/"},
        {"🔥热度优先", "/hot/"},
        {"中文字幕", "/categories/chinese-subtitle/"},
        {"👩女优列表", "/models/"},
        {"无码解放", "/categories/uncensored/"},
        {"丝袜美腿", "/categories/pantyhose/"},
        {"主奴调教", "/categories/bdsm/"},
        {"盗摄偷拍", "/categories/private-cam/"},
        {"制服诱惑", "/categories/uniform/"},
    };
    static final JBProxy JB = new JBProxy();
    private static final String[] TAILS = {ZakaSec.s(85), "| 免费在线高清 | JAD MISS AV", "免费在线高清", "JAD MISS AV"};
    private String host = HOSTS[0];
    private String ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";
    private final Map<String, Object[]> cache = new HashMap<String, Object[]>();

    @Override
    public void init(Context context, String str) {
        ZakaGate.attach(context, str);
        this.host = HOSTS[0];
        JB.sp = this;
        JB.site = this.host;
        ZakaProxy.register("jable", JB);
        if (str == null) return;
        String strTrim = str.trim();
        if (strTrim.length() == 0) return;
        if (strTrim.startsWith("{")) {
            try {
                String strOptString = new JSONObject(strTrim).optString("host", "");
                if (strOptString.length() > 6) {
                    if (!strOptString.startsWith("http")) strOptString = "https://" + strOptString;
                    int i = strOptString.indexOf(47, 8);
                    if (i > 8) strOptString = strOptString.substring(0, i);
                    this.host = strOptString;
                    JB.site = this.host;
                    ZakaProxy.register("jable", JB);
                }
                return;
            } catch (Throwable th) {
                return;
            }
        }
        if (strTrim.startsWith("http")) {
            int i = strTrim.indexOf(47, 8);
            if (i > 8) strTrim = strTrim.substring(0, i);
            this.host = strTrim;
        }
        JB.site = this.host;
        ZakaProxy.register("jable", JB);
    }

    @Override
    public String getName() { return NAV_SITE; }

    @Override
    public void destroy() { this.cache.clear(); }

    @Override
    public boolean manualVideoCheck() { return false; }

    @Override
    public boolean isVideoFormat(String str) {
        if (str == null) return false;
        String lower = str.toLowerCase();
        return lower.contains("/pumpres/") || lower.contains(".m3u8")
                || lower.contains(".mp4") || lower.contains(".ts");
    }

    @Override
    public Object[] proxy(Map<String, String> map) throws Exception {
        return ZakaProxy.dispatch(map);
    }

    private Map<String, String> headers(String str) {
        Map<String, String> map = ZakaHttp.hdr(
                "User-Agent", this.ua,
                "Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8",
                "Accept-Encoding", "gzip, deflate",
                "Cookie", "x-index-auth=authed",
                "Upgrade-Insecure-Requests", "1");
        if (str == null || str.length() <= 0) str = this.host + "/";
        map.put("Referer", str);
        return map;
    }

    private String fetch(String str) {
        String url = str == null ? "" : str.trim();
        if (url.length() == 0) return "";
        if (url.startsWith("//")) url = "https:" + url;
        if (url.startsWith("/")) url = this.host + url;
        Object[] hit = this.cache.get(url);
        if (hit != null && System.currentTimeMillis() - ((Long) hit[0]).longValue() < PAGE_TTL) {
            return (String) hit[1];
        }
        String body = ZakaHttp.get(url, headers(this.host + "/"), this.host + "/", 15000);
        if (!looksOk(body)) {
            ZakaNav.report(NAV_SITE, this.host, false);
            String resolved = resolveHost();
            if (resolved.length() > 0 && !resolved.equals(this.host)) {
                String retry = ZakaHttp.get(url.replace(this.host, resolved),
                        headers(resolved + "/"), resolved + "/", 15000);
                if (looksOk(retry)) {
                    this.host = resolved;
                    ZakaNav.report(NAV_SITE, resolved, true);
                    body = retry;
                }
            }
        }
        String out = body != null ? body : "";
        this.cache.put(url, new Object[]{Long.valueOf(System.currentTimeMillis()), out});
        return out;
    }

    private static boolean looksOk(String str) {
        if (str == null || str.length() < 2000) return false;
        String lower = str.toLowerCase();
        if (lower.contains("just a moment") || lower.contains("cf_chl")
                || lower.contains("challenge-form") || lower.contains("attention required")) {
            return false;
        }
        return !(lower.contains("继续访问") && !lower.contains("video-img-box"));
    }

    private static String resolveHost() {
        try {
            String best = ZakaNav.best(NAV_SITE);
            if (best != null && best.length() > 8) {
                String origin = ZakaHttp.origin(best);
                return origin.length() > 8 ? origin : "";
            }
            return "";
        } catch (Throwable th) {
            return "";
        }
    }

    @Override
    public String homeContent(boolean z) throws Exception {
        String guard = ZakaGate.guard(this, "home");
        if (guard != null) return guard;
        JSONObject out = new JSONObject();
        JSONArray classes = new JSONArray();
        HashSet<String> seen = new HashSet<String>();
        // Fixed head rows first, then the site's real categories flattened
        // as first-level rows straight from the /categories/ index.
        String[][] head = {CLASSES[0], CLASSES[1], CLASSES[2], CLASSES[3]};
        for (String[] row : head) {
            if (seen.add(row[1])) classes.put(classRow(row[0], row[1]));
        }
        boolean flattened = false;
        try {
            JSONArray folders = parseFolders(fetch("/categories/"), "cat", "/categories/");
            for (int i = 0; i < folders.length(); i++) {
                JSONObject card = folders.optJSONObject(i);
                if (card == null) continue;
                String path = card.optString("folder_id", "");
                String name = card.optString("vod_name", "");
                if (path.length() == 0 || name.length() == 0) continue;
                if (path.contains("chinese-subtitle")) continue; // already a head row
                if (seen.add(path)) {
                    classes.put(classRow(name, path));
                    flattened = true;
                }
            }
        } catch (Throwable ignored) {
        }
        if (!flattened) {
            for (int i = 4; i < CLASSES.length; i++) {
                if (seen.add(CLASSES[i][1])) classes.put(classRow(CLASSES[i][0], CLASSES[i][1]));
            }
        }
        out.put("class", classes);
        // The class table must survive a failed home list fetch: if this
        // throws, the shell loses every category and shows only 全部.
        JSONArray list;
        try {
            list = parseCards(fetch("/latest-updates/"), "最新更新");
        } catch (Throwable ignored) {
            list = new JSONArray();
        }
        out.put("list", list);
        return out.toString();
    }

    private static JSONObject classRow(String name, String typeId) throws Exception {
        JSONObject row = new JSONObject();
        row.put("type_name", name);
        row.put("type_id", typeId);
        return row;
    }

    @Override
    public String homeVideoContent() throws Exception {
        JSONObject out = new JSONObject();
        out.put("list", parseCards(fetch("/latest-updates/"), "最新更新"));
        return out.toString();
    }

    private static String pageUrl(String str, int i) {
        if (i > 1) return str.endsWith("/") ? str + i + "/" : str + "/" + i + "/";
        return str;
    }

    private static String fromUrl(String str, int i) {
        String base = str;
        int q = base.indexOf('?');
        if (q >= 0) base = base.substring(0, q);
        if (!base.endsWith("/")) base += "/";
        return i > 1 ? base + "?from=" + i : base;
    }

    @Override
    public String categoryContent(String str, String str2, boolean z,
            HashMap<String, String> map) throws Exception {
        String guard = ZakaGate.guard(this, "cat");
        if (guard != null) return guard;
        int page = 1;
        try {
            page = Integer.parseInt(str2 == null ? "1" : str2.trim());
        } catch (Throwable ignored) {
        }
        if (page < 1) page = 1;
        String tid = str == null ? "" : str.trim();
        if (tid.startsWith("folder@")) tid = tid.substring(7);
        if (tid.startsWith("folder:")) tid = tid.substring(7);
        if (tid.length() == 0) tid = "/latest-updates/";
        // Bare slugs from the py/Haikuo model map onto direct paths.
        if ("models".equals(tid)) tid = "/models/";
        else if ("categories".equals(tid)) tid = "/categories/";
        else if ("latest-updates".equals(tid) || "hot".equals(tid)) tid = "/" + tid + "/";
        else if ("chinese-subtitle".equals(tid)) tid = "/categories/chinese-subtitle/";
        else if (!tid.startsWith("http") && !tid.startsWith("/")) tid = "/" + tid;
        if (tid.startsWith(this.host)) tid = tid.substring(this.host.length());
        String label = labelOf(tid);
        String url = tid.startsWith("http") ? tid : pageUrl(tid, page);
        String html = fetch(url);
        JSONArray cards = parseCards(html, label);
        if (cards.length() == 0) {
            cards = parseFolders(html, folderMode(tid), url);
        }
        if (cards.length() == 0 && page > 1 && !tid.startsWith("http")) {
            // KVS pagination is ?from=N on jable.tv; mirror hosts kept the
            // /N/ form. Try the other form before giving up.
            String alt = fromUrl(tid, page);
            if (!alt.equals(url)) {
                String altHtml = fetch(alt);
                cards = parseCards(altHtml, label);
                if (cards.length() == 0) cards = parseFolders(altHtml, folderMode(tid), alt);
                if (cards.length() > 0) { url = alt; html = altHtml; }
            }
        }
        if (cards.length() == 0 && page == 1) {
            cards.put(diagnosticCard(label, url, html));
        }
        JSONObject out = new JSONObject();
        out.put("page", page);
        out.put("pagecount", cards.length() >= 20 ? page + 1 : page);
        out.put("limit", cards.length());
        out.put("total", cards.length() >= 20 ? 999999 : cards.length());
        out.put("list", cards);
        return out.toString();
    }

    private JSONObject diagnosticCard(String label, String url, String html) throws Exception {
        JSONObject card = new JSONObject();
        int len = html == null ? 0 : html.length();
        card.put("vod_id", url);
        card.put("vod_name", "暂无内容（" + label + " 拉取 " + len + " 字节，解析 0 条，路径 " + url + "）");
        card.put("vod_pic", "");
        card.put("pic_empty", true);
        card.put("vod_remarks", "诊断");
        card.put("type_name", label);
        card.put("category", label);
        card.put("vod_class", label);
        return card;
    }

    private static String labelOf(String tid) {
        String t = tid == null ? "" : tid.toLowerCase();
        if (t.contains("/models")) return "女优";
        if (t.contains("chinese-subtitle")) return "中文字幕";
        if (t.contains("/latest-updates")) return "最新更新";
        if (t.contains("/hot")) return "热门";
        if (t.contains("/tags")) return "标签";
        if (t.contains("/categories")) return "分类";
        return "影视";
    }

    private static String folderMode(String str) {
        String lower = str == null ? "" : str.toLowerCase();
        return lower.contains("/models") ? "model" : lower.contains("/tags") ? "tag" : "cat";
    }

    // ---- cover extraction (same scoring口径 as py _img_of) ----

    private String absUrl(String raw) {
        String u = raw == null ? "" : unesc(raw).trim();
        if (u.startsWith("//")) return "https:" + u;
        if (u.startsWith("/")) return this.host + u;
        if (u.length() > 0 && !u.startsWith("http")) {
            return this.host + "/" + u.replaceFirst("^\\./", "");
        }
        return u;
    }

    private String picWithReferer(String raw) {
        String u = absUrl(raw);
        if (u.startsWith("http") && !u.contains("@Referer=") && !u.contains("@headers=")) {
            return u + "@Referer=" + this.host + "/";
        }
        return u;
    }

    private static String attrOf(String tag, String name) {
        Matcher m = Pattern.compile(
                "\\b" + Pattern.quote(name) + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))",
                Pattern.CASE_INSENSITIVE).matcher(tag == null ? "" : tag);
        if (!m.find()) return "";
        String v = m.group(1) != null ? m.group(1) : m.group(2) != null ? m.group(2) : m.group(3);
        return unesc(v == null ? "" : v).trim();
    }

    private static String srcsetBest(String value) {
        String best = "";
        double bestScore = -1;
        for (String part : (value == null ? "" : value).split(",")) {
            String[] bits = part.trim().split("\\s+");
            if (bits.length == 0 || bits[0].length() == 0) continue;
            double score = 0;
            if (bits.length > 1) {
                Matcher m = Pattern.compile("(\\d+(?:\\.\\d+)?)(w|x)$",
                        Pattern.CASE_INSENSITIVE).matcher(bits[1]);
                if (m.find()) {
                    score = Double.parseDouble(m.group(1))
                            * ("x".equalsIgnoreCase(m.group(2)) ? 1000 : 1);
                }
            }
            if (score >= bestScore) { bestScore = score; best = bits[0]; }
        }
        return best;
    }

    private static class PicCand {
        final int score; final int order; final String url;
        PicCand(int score, int order, String url) {
            this.score = score; this.order = order; this.url = url;
        }
    }

    private void addPic(List<PicCand> out, String raw, int score) {
        String u = raw == null ? "" : unesc(raw).trim();
        if (u.length() == 0 || u.startsWith("data:") || u.startsWith("blob:")) return;
        String lower = u.toLowerCase();
        String[] bad = {"blank.", "placeholder", "loading.", "spinner", "transparent.",
                "spacer.", "default-avatar", "no-image", "noimage"};
        for (String b : bad) if (lower.contains(b)) score -= 500;
        if (lower.split("\\?")[0].endsWith(".svg")) score -= 300;
        if (Pattern.compile("\\.(?:jpe?g|png|webp)(?:[?#]|$)").matcher(lower).find()) score += 40;
        String[] good = {"model", "actress", "avatar", "cover", "thumb", "preview", "poster"};
        for (String g : good) if (lower.contains(g)) { score += 25; break; }
        out.add(new PicCand(score, out.size(), absUrl(u)));
    }

    /** Best cover URL in a card context, or "" when the site has none. */
    private String picOf(String ctx) {
        if (ctx == null || ctx.length() == 0) return "";
        List<PicCand> cands = new ArrayList<PicCand>();
        Matcher tags = Pattern.compile("<(?:img|source)\\b[^>]*>",
                Pattern.CASE_INSENSITIVE).matcher(ctx);
        String[][] imgAttrs = {
            {"data-src", "120"}, {"data-original", "115"}, {"data-lazy-src", "110"},
            {"data-lazy", "105"}, {"data-lazyload", "109"}, {"data-echo", "104"},
            {"data-avatar", "118"}, {"data-photo", "101"}, {"data-thumb", "102"},
            {"data-url", "100"}, {"data-image", "95"},
            {"data-bg", "90"}, {"data-background", "90"},
        };
        while (tags.find()) {
            String tag = tags.group();
            for (String[] a : imgAttrs) addPic(cands, attrOf(tag, a[0]), Integer.parseInt(a[1]));
            addPic(cands, srcsetBest(attrOf(tag, "data-srcset")), 108);
            addPic(cands, srcsetBest(attrOf(tag, "srcset")), 88);
            addPic(cands, attrOf(tag, "src"), 70);
        }
        Matcher boxes = Pattern.compile("<(?:div|a|span|li|article|section|video)\\b[^>]*>",
                Pattern.CASE_INSENSITIVE).matcher(ctx);
        String[][] boxAttrs = {
            {"data-src", "96"}, {"data-original", "94"}, {"data-lazy-src", "92"},
            {"data-image", "90"}, {"data-bg", "88"}, {"data-background", "88"},
            {"data-cover", "86"}, {"data-thumb", "84"}, {"poster", "84"}, {"data-poster", "86"},
        };
        while (boxes.find()) {
            String tag = boxes.group();
            for (String[] a : boxAttrs) addPic(cands, attrOf(tag, a[0]), Integer.parseInt(a[1]));
            String style = attrOf(tag, "style");
            Matcher bg = Pattern.compile("url\\(\\s*['\"]?([^'\")]+)",
                    Pattern.CASE_INSENSITIVE).matcher(style);
            while (bg.find()) addPic(cands, bg.group(1), 98);
        }
        String unescaped = ctx.replace("\\/", "/");
        Matcher json = Pattern.compile(
                "https?://[^\\s\"'<>\\\\]+/(?:contents/(?:models|avatars?)|models|avatars?|actress)/[^\\s\"'<>\\\\]+?\\.(?:jpe?g|png|webp)(?:\\?[^\\s\"'<>\\\\]*)?",
                Pattern.CASE_INSENSITIVE).matcher(unescaped);
        while (json.find()) addPic(cands, json.group(), 82);
        PicCand best = null;
        for (PicCand c : cands) {
            if (best == null || c.score > best.score
                    || (c.score == best.score && c.order < best.order)) best = c;
        }
        if (best == null || best.score < 0) return "";
        return picWithReferer(best.url);
    }

    private JSONArray parseCards(String html, String label) throws Exception {
        JSONArray out = new JSONArray();
        if (html == null || html.length() < 500) return out;
        List<String> chunks = splitChunks(html, "class=\"video-img-box");
        Pattern hrefPat = Pattern.compile(
                "href=[\"'](?:https?://[^\"']*?)?(/videos/([A-Za-z0-9._-]+)/)[\"']");
        Pattern titlePat = Pattern.compile(
                "<h[1-6][^>]*class=\"[^\"]*title[^\"]*\"[^>]*>\\s*<a[^>]*>([\\s\\S]{2,400}?)</a>",
                Pattern.CASE_INSENSITIVE);
        Pattern labelPat = Pattern.compile("<span class=\"label\">([^<]{2,24})</span>");
        HashSet<String> seen = new HashSet<String>();
        for (String chunk : chunks) {
            Matcher m = hrefPat.matcher(chunk);
            if (!m.find()) continue;
            String path = m.group(1);
            String slug = m.group(2);
            if (slug.length() < 2 || !seen.add(slug.toLowerCase())) continue;
            Matcher tm = titlePat.matcher(chunk);
            String title = tm.find() ? cleanTitle(strip(tm.group(1))) : "";
            if (title.length() == 0) {
                Matcher am = Pattern.compile("title=[\"']([^\"']{2,200})[\"']")
                        .matcher(chunk);
                if (am.find()) title = cleanTitle(am.group(1));
            }
            String code = codeOf(slug);
            if (title.length() == 0) title = slug.toUpperCase();
            else if (code.length() > 0 && !title.toUpperCase().contains(code)) {
                title = code + " " + title;
            }
            String pic = picOf(chunk);
            String remark = "";
            Matcher lm = labelPat.matcher(chunk);
            while (lm.find()) {
                String v = lm.group(1).trim();
                if (v.matches("\\d{1,2}:\\d{2}(:\\d{2})?")) { remark = v; break; }
            }
            if (remark.length() == 0) remark = code.length() > 0 ? code : "Jable·免代理";
            if (pic.length() == 0) remark = (remark + " · 封面空").replaceAll("^ · ", "");
            JSONObject card = new JSONObject();
            card.put("vod_id", this.host + path);
            card.put("vod_name", title);
            card.put("vod_pic", pic);
            card.put("pic_empty", pic.length() == 0);
            card.put("vod_remarks", remark);
            card.put("type_name", label);
            card.put("category", label);
            card.put("vod_class", label);
            out.put(card);
        }
        return out;
    }

    private static List<String> splitChunks(String str, String marker) {
        ArrayList<String> out = new ArrayList<String>();
        int i = 0;
        while (true) {
            int start = str.indexOf(marker, i);
            if (start < 0) break;
            int next = str.indexOf(marker, start + marker.length());
            if (next < 0) next = Math.min(str.length(), start + 6000);
            out.add(str.substring(start, Math.min(str.length(), next)));
            if (next >= str.length()) break;
            i = next;
        }
        return out;
    }

    private JSONArray parseFolders(String html, String mode, String pageUrl) throws Exception {
        JSONArray out = new JSONArray();
        if (html == null || html.length() < 500) return out;
        String kind = "model".equals(mode) ? "models" : "tag".equals(mode) ? "tags" : "categories";
        String label = "model".equals(mode) ? "女优" : "tag".equals(mode) ? "标签" : "分类";
        Pattern hrefPat = Pattern.compile(
                "href=[\"'](?:https?://[^\"']*?)?(/" + kind + "/([^\"'?#/]+)/)[\"']");
        List<int[]> spans = new ArrayList<int[]>();
        List<String[]> hits = new ArrayList<String[]>();
        Matcher m = hrefPat.matcher(html);
        while (m.find()) {
            spans.add(new int[]{m.start(), m.end()});
            hits.add(new String[]{m.group(1), m.group(2)});
        }
        HashSet<String> seen = new HashSet<String>();
        for (int k = 0; k < hits.size(); k++) {
            String path = hits.get(k)[0];
            String slug = hits.get(k)[1];
            if (slug.length() == 0 || !seen.add(slug.toLowerCase())) continue;
            if (isLangSlug(slug) || isJunkSlug(slug)) continue;
            // Card context: from the card container before this href to the
            // next card's container, so a neighbour's photo/name cannot leak.
            int hrefPos = spans.get(k)[0];
            int lower = k > 0 ? spans.get(k - 1)[1] : 0;
            int start = cardStart(html, lower, hrefPos);
            int end = Math.min(html.length(), hrefPos + 3200);
            for (int n = k + 1; n < hits.size(); n++) {
                if (hits.get(n)[0].equals(path)) continue;
                int nextStart = cardStart(html, hrefPos, spans.get(n)[0]);
                end = Math.min(end, nextStart > hrefPos ? nextStart : spans.get(n)[0]);
                break;
            }
            String ctx = html.substring(start, Math.max(start, end));
            String name = folderName(ctx, slug, hrefPos - start);
            if (name.length() == 0 || isLangName(name) || isJunkName(name)) continue;
            String pic = picOf(ctx);
            String remark = "";
            Matcher cm = Pattern.compile("([\\d,]+)\\s*部(?:影片|作品|视频)?").matcher(strip(ctx));
            if (cm.find()) remark = cm.group(1) + " 部";
            if (remark.length() == 0) remark = label;
            if (pic.length() == 0) remark = (remark + " · 封面空").replaceAll("^ · ", "");
            JSONObject card = new JSONObject();
            card.put("vod_id", "folder@" + path);
            card.put("vod_name", name);
            card.put("vod_pic", pic);
            card.put("pic_empty", pic.length() == 0);
            card.put("vod_tag", "folder");
            card.put("kind", "folder");
            card.put("folder_id", path);
            card.put("drill_id", path);
            card.put("vod_remarks", remark);
            card.put("type_name", label);
            card.put("category", label);
            card.put("vod_class", label);
            out.put(card);
        }
        return out;
    }

    private static int cardStart(String html, int lower, int hrefPos) {
        Pattern pat = Pattern.compile(
                "<(?:div|li|article|section)\\b[^>]*(?:class|id)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]*))[^>]*>",
                Pattern.CASE_INSENSITIVE);
        Matcher m = pat.matcher(html);
        m.region(Math.max(0, lower), Math.max(lower, hrefPos));
        int first = -1;
        int last = -1;
        String[] keys = {"box", "card", "item", "model", "actress", "video", "thumb", "cover", "avatar"};
        while (m.find()) {
            String cls = m.group(1) != null ? m.group(1)
                    : m.group(2) != null ? m.group(2) : m.group(3);
            String low = cls == null ? "" : cls.toLowerCase();
            boolean hit = false;
            for (String key : keys) if (low.contains(key)) { hit = true; break; }
            if (!hit || hrefPos - m.start() > 2600) continue;
            if (first < 0) first = m.start();
            last = m.start();
        }
        if (first >= 0) return first;
        int anchor = html.lastIndexOf("<a", hrefPos);
        return anchor >= 0 && hrefPos - anchor <= 500 ? anchor : hrefPos;
    }

    private static boolean isLangSlug(String slug) {
        String s = slug == null ? "" : slug.toLowerCase();
        String[] langs = {"ja", "jp", "en", "zh", "zh-tw", "zh-cn", "tw", "cn", "ko", "kr",
                "japanese", "english", "chinese", "korean", "language", "languages"};
        for (String l : langs) if (l.equals(s)) return true;
        return false;
    }

    private static boolean isLangName(String name) {
        String[] langs = {"日本語", "日文", "英文", "中文", "繁體中文", "繁体中文", "简体中文",
                "簡體中文", "한국어", "韩文", "english", "japanese", "chinese", "korean",
                "language", "languages", "语言", "語言"};
        for (String l : langs) if (l.equalsIgnoreCase(name)) return true;
        return false;
    }

    private static boolean isJunkSlug(String slug) {
        String s = slug == null ? "" : slug.toLowerCase();
        String[] junk = {"login", "signin", "sign-in", "register", "signup",
                "sign-up", "logout", "home", "search", "upload", "premium",
                "vip", "member", "members", "account", "profile"};
        for (String j : junk) if (j.equals(s)) return true;
        return false;
    }

    private static boolean isJunkName(String name) {
        String[] junk = {"登入", "登录", "登陆", "註冊", "注册", "login",
                "log in", "sign in", "signin", "register", "sign up",
                "signup", "登出", "退出", "logout", "首頁", "首页", "home",
                "搜尋", "搜索", "search", "上傳", "上传", "upload",
                "會員", "会员", "premium", "vip"};
        for (String j : junk) if (j.equalsIgnoreCase(name)) return true;
        return false;
    }

    /** Folder display name: title/aria-label/name elements first, then the
     *  longest CJK segment, with repeated-prefix dedupe ("仲 仲 仲間あずみ"). */
    private static String folderName(String ctx, String slug, int hrefOffset) {
        List<String> cands = new ArrayList<String>();
        Matcher tm = Pattern.compile("(?:title|aria-label)=[\"']([^\"']{1,80})[\"']",
                Pattern.CASE_INSENSITIVE).matcher(ctx);
        while (tm.find()) cands.add(tm.group(1));
        Matcher hm = Pattern.compile("<h[1-6][^>]*>([\\s\\S]{1,120}?)</h[1-6]>",
                Pattern.CASE_INSENSITIVE).matcher(ctx);
        while (hm.find()) cands.add(strip(hm.group(1)));
        Matcher nm = Pattern.compile(
                "<(?:span|div|p)[^>]*class=\"[^\"]*(?:name|title)[^\"]*\"[^>]*>([\\s\\S]{1,120}?)</(?:span|div|p)>",
                Pattern.CASE_INSENSITIVE).matcher(ctx);
        while (nm.find()) cands.add(strip(nm.group(1)));
        cands.add(closestText(ctx, Math.min(hrefOffset, ctx.length())));
        String best = "";
        int bestScore = -1;
        for (String raw : cands) {
            String name = cleanFolderName(raw);
            if (name.length() < 2 || isLangName(name)) continue;
            int score = name.length();
            if (Pattern.compile("[\\u3040-\\u30ff\\u3400-\\u9fff]").matcher(name).find()) score += 20;
            if (name.contains(" ")) score -= 5;
            if (score > bestScore) { bestScore = score; best = name; }
        }
        if (best.length() == 0) {
            best = cleanFolderName(slug.replace('-', ' ').replace('_', ' '));
        }
        if (best.length() > 40) best = best.substring(0, 40) + "…";
        return best;
    }

    static String cleanFolderName(String raw) {
        String s = strip(raw == null ? "" : raw);
        s = s.replaceAll("\\d[\\d,]*\\s*部\\s*(?:影片|作品|视频|片)?", " ");
        s = s.replaceAll("(?i)\\d[\\d,]*\\s*(?:videos?|影片|作品)", " ");
        s = s.replaceAll("\\s+", " ").trim();
        if (s.equals("部") || s.equals("部影片") || s.equals("部作品")
                || s.equals("影片") || s.equals("作品") || s.equals("视频")) return "";
        s = s.replaceAll("^(?:女优|分類|分类|標籤|标签)\\s*[:：]\\s*", "").trim();
        while (true) {
            String[] parts = s.split(" ");
            if (parts.length >= 2 && parts[0].length() == 1
                    && parts[1].startsWith(parts[0])
                    && (parts.length >= 3 || parts[1].length() >= 3)) {
                StringBuilder sb = new StringBuilder();
                for (int i = 1; i < parts.length; i++) {
                    if (sb.length() > 0) sb.append(' ');
                    sb.append(parts[i]);
                }
                s = sb.toString().trim();
                continue;
            }
            break;
        }
        while (s.length() >= 4 && s.charAt(0) == s.charAt(1) && s.charAt(1) == s.charAt(2)
                && !Character.isWhitespace(s.charAt(3))) {
            s = s.substring(1);
        }
        return s.trim();
    }

    private static String closestText(String str, int i) {
        int gt = str.indexOf(62, i);
        if (gt < 0) return "";
        int lt = str.indexOf(60, gt + 1);
        if (lt < 0) lt = Math.min(str.length(), gt + 60);
        return str.substring(Math.min(str.length(), gt + 1), Math.min(str.length(), lt));
    }

@Override
public String detailContent(List<String> list) throws Exception {
String gate = ZakaGate.detail(this,
(list == null || list.isEmpty())? "": list.get(0));
if (gate!= null) return gate;
String id = (list == null || list.size() == 0)? "": String.valueOf(list.get(0)).trim();
JSONObject out = new JSONObject();
JSONArray arr = new JSONArray();
out.put("list", arr);
if (id.length() == 0) return out.toString();
if (id.startsWith("folder@")) id = id.substring(7);
if (id.startsWith("folder:")) id = id.substring(7);
if (!id.startsWith("http")) {
id = this.host + (id.startsWith("/")? id: "/" + id);
}
String html = fetch(id);
String title = between(html, "property=\"og:title\" content=\"", "\"");
if (title.length() == 0) title = between(html, "<title>", "</title>");
title = cleanTitle(strip(title));
if (title.length() == 0) title = "精彩视频";
String pic = between(html, "property=\"og:image\" content=\"", "\"");
if (pic.length() == 0) {
Matcher pm = Pattern.compile("data-poster=[\"']([^\"']{8,400})[\"']").matcher(html);
if (pm.find()) pic = pm.group(1);
}
pic = picWithReferer(pic);
String desc = between(html, "property=\"og:description\" content=\"", "\"");
desc = unesc(desc).trim();
ArrayList<String> actors = new ArrayList<String>();
Matcher am = Pattern.compile("<a[^>]*href=[\"'][^\"']*/models/[^\"']*[\"'][^>]*title=[\"']([^\"']{1,40})[\"']")
.matcher(html);
while (am.find()) {
String name = cleanFolderName(am.group(1));
if (name.length() > 0 &&!actors.contains(name)) actors.add(name);
}
if (actors.size() == 0) {
Matcher am2 = Pattern.compile("<a class=\"model\"[^>]*>[\\s\\S]{0,80}?<span[^>]*>([^<]{1,20})</span>")
.matcher(html);
while (am2.find()) {
String name = cleanFolderName(am2.group(1));
if (name.length() > 0 &&!actors.contains(name)) actors.add(name);
}
}
// Full tag cloud: every /tags/ and /categories/ link on the detail
// page, in page order, deduplicated. The detail tag chips are a
// kept feature; never trim this list.
ArrayList<String> tags = new ArrayList<String>();
Matcher tagM = Pattern.compile(
"href=[\"'][^\"']*/(?:tags|categories)/[^\"'?#/]+/?[\"'][^>]*>([\\s\\S]{1,80}?)</a>",
Pattern.CASE_INSENSITIVE).matcher(html);
while (tagM.find()) {
String name = cleanFolderName(strip(tagM.group(1)));
if (name.length() >= 1 && name.length() <= 30 &&!tags.contains(name)
&&!isLangName(name)) {
tags.add(name);
}
}
Matcher dm = Pattern.compile("上市于\\s*(\\d{4}-\\d{2}-\\d{2})").matcher(html);
String date = dm.find()? dm.group(1): "";
Matcher durM = Pattern.compile("(\\d{1,2}:\\d{2}:\\d{2})")
.matcher(between(html, "class=\"video-img-box", "</section>"));
String duration = durM.find()? durM.group(1): "";
if (duration.length() == 0) {
Matcher dur2 = Pattern.compile("<span class=\"label\">(\\d{1,2}:\\d{2}(:\\d{2})?)</span>")
.matcher(html);
if (dur2.find()) duration = dur2.group(1);
}
// Stills: contents/videos_screenshots images, page order, deduped.
ArrayList<String> stills = new ArrayList<String>();
Matcher sm = Pattern.compile(
"(https?://[^\\s\"'<>]+/contents/videos_screenshots/[^\\s\"'<>]+\\.(?:jpg|jpeg|png|webp))",
Pattern.CASE_INSENSITIVE).matcher(html.replace("\\/", "/"));
while (sm.find() && stills.size() < 20) {
String u = picWithReferer(sm.group(1));
if (!stills.contains(u)) stills.add(u);
}
String hls = extractHls(html);
ArrayList<String> from = new ArrayList<String>();
ArrayList<String> urls = new ArrayList<String>();
from.add("Jable·免代理");
urls.add("正片$" + JBFrom(id));
if (hls.length() > 0) {
from.add("Jable·直连");
urls.add("备用$" + hls);
}
StringBuilder content = new StringBuilder();
content.append("免代理直连 · 反盗链由本地代理转发\n");
content.append("").append(this.host).append("\n");
if (duration.length() > 0) content.append("").append(duration).append("\n");
if (date.length() > 0) content.append("").append(date).append("\n");
if (actors.size() > 0) content.append("").append(join(actors, " / ")).append("\n");
if (tags.size() > 0) content.append("").append(join(tags, " ")).append("\n");
if (desc.length() > 0) content.append(desc).append("\n");
JSONObject vod = new JSONObject();
vod.put("vod_id", id);
vod.put("vod_name", title);
vod.put("vod_pic", pic);
vod.put("pic_empty", pic.length() == 0);
vod.put("vod_remarks", duration.length() > 0? duration
: codeOf(title).length() > 0? codeOf(title): "Jable·免代理");
vod.put("vod_content", ZakaBrand.wrap(content.toString()));
vod.put("vod_actor", join(actors, " "));
vod.put("vod_tag", join(tags, ","));
vod.put("type_name", tags.size() > 0? tags.get(0): "影视");
vod.put("category", tags.size() > 0? tags.get(0): "影视");
vod.put("vod_class", join(tags, " "));
if (date.length() > 0) vod.put("vod_year", date.substring(0, 4));
if (stills.size() > 0) {
JSONArray pics = new JSONArray();
for (String s: stills) pics.put(s);
vod.put("pics", pics);
vod.put("vod_pics", join(stills, "$$"));
vod.put("stills", pics);
}
vod.put("vod_play_from", join(from, "$$$"));
vod.put("vod_play_url", join(urls, "$$$"));
arr.put(vod);
return out.toString();
}

static String extractHls(String str) {
if (str == null) return "";
Matcher m = Pattern.compile("hlsUrl\\s*=\\s*'([^']+\\.m3u8[^']*)'").matcher(str);
if (m.find()) return m.group(1).trim();
Matcher m2 = Pattern.compile("hlsUrl\\s*=\\s*\"([^\"]+\\.m3u8[^\"]*)\"").matcher(str);
return m2.find()? m2.group(1).trim(): "";
}

static String JBFrom(String str) {
JSONObject json = new JSONObject();
try {
json.put("d", str);
} catch (Throwable ignored) {
}
return ZakaProxy.url("jable", "hls", json);
}

@Override
public String playerContent(String flag, String id, List<String> vipFlags) throws Exception {
String guard = ZakaGate.guard(this, "play");
if (guard!= null) return guard;
String url = id == null? "": id.trim();
JSONObject out = new JSONObject();
out.put("parse", 0);
out.put("jx", 0);
out.put("url", url);
out.put("format", "application/x-mpegURL");
out.put("contentType", "application/x-mpegURL");
JSONObject header = new JSONObject();
header.put("User-Agent", this.ua);
header.put("Referer", this.host + "/");
header.put("Origin", this.host);
out.put("header", header.toString());
return out.toString();
}

@Override
public String searchContent(String key, boolean quick) throws Exception {
String guard = ZakaGate.guard(this, "search");
return guard!= null? guard: searchContent(key, quick, "1");
}

@Override
public String searchContent(String key, boolean quick, String pg) throws Exception {
String guard = ZakaGate.guard(this, "search");
if (guard!= null) return guard;
int page = 1;
try {
page = Integer.parseInt(pg == null? "1": pg.trim());
} catch (Throwable ignored) {
}
if (page < 1) page = 1;
String kw = key == null? "": key.trim();
JSONObject out = new JSONObject();
if (kw.length() == 0) {
out.put("list", new JSONArray());
return out.toString();
}
String path = "/search/" + ZakaHttp.enc(kw) + "/";
String html = fetch(pageUrl(path, page));
JSONArray cards = parseCards(html, "搜索");
if (cards.length() == 0 && page > 1) {
cards = parseCards(fetch(fromUrl(path, page)), "搜索");
}
out.put("page", page);
out.put("pagecount", cards.length() >= 20? page + 1: page);
out.put("limit", cards.length());
out.put("total", cards.length() >= 20? 999999: cards.length());
out.put("list", cards);
return out.toString();
}

@Override
public String action(String action) throws Exception {
JSONObject out = new JSONObject();
out.put("msg", "Jable 免代理源运行正常 · " + this.host);
return out.toString();
}

@Override
public String liveContent(String url) { return "";}

    static final class JBProxy implements ZakaProxy.Handler {
        volatile ZakaJableAmns sp;
        volatile String site = ZakaJableAmns.HOSTS[0];
        private final Map<String, Object[]> hlsCache = new HashMap<String, Object[]>();

        @Override
        public Object[] handle(JSONObject json, Map<String, String> map) throws Exception {
            String type = ZakaProxy.str(map, "type");
            ZakaJableAmns spider = this.sp;
            String host = spider != null ? spider.host : this.site;
            Map<String, String> headers = ZakaProxy.headers(
                    "User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                    "Accept", "*/*",
                    "Accept-Language", "zh-CN,zh;q=0.9,en;q=0.8",
                    "Referer", host + "/",
                    "Origin", host);
            if ("hls".equals(type)) {
                String detail = json.optString("d", "");
                String direct = json.optString("u", "");
                String hls = "";
                if (direct.length() > 8) hls = direct;
                else if (detail.length() > 8 && spider != null) hls = spider.freshHls(detail);
                else if (detail.length() > 8) hls = detail;
                if (hls.length() < 8) return ZakaProxy.err(502, "no stream");
                Object[] fetched = follow(hls, headers, 20000);
                if (fetched == null) return ZakaProxy.err(502, "m3u8 fetch fail");
                String finalUrl = (String) fetched[0];
                String body = new String((byte[]) fetched[1], "UTF-8");
                if (!body.contains("#EXTM3U")) return ZakaProxy.err(502, "not m3u8");
                StringBuilder sb = new StringBuilder();
                for (String line : body.split("\n")) {
                    String t = line.trim();
                    if (t.length() > 0 && !t.startsWith("#")) {
                        String resolved = ZakaProxy.resolve(finalUrl, t);
                        JSONObject payload = new JSONObject();
                        payload.put("u", resolved);
                        sb.append(ZakaProxy.url("jable",
                                resolved.contains(".m3u8") ? "hls" : "seg", payload)).append('\n');
                    } else if (t.startsWith("#EXT-X-KEY") || t.startsWith("#EXT-X-MAP")) {
                        sb.append(fixUri(t, finalUrl)).append('\n');
                    } else {
                        sb.append(line).append('\n');
                    }
                }
                return ZakaProxy.ok("application/vnd.apple.mpegurl", sb.toString());
            }
            if ("seg".equals(type) || "key".equals(type)) {
                String url = json.optString("u", "");
                if (url.length() < 8) return ZakaProxy.err(404, "no seg");
                Object[] fetched = follow(url, headers, 30000);
                if (fetched == null) return ZakaProxy.err(404, "seg fetch fail");
                byte[] bytes = (byte[]) fetched[1];
                if (bytes == null || bytes.length == 0) return ZakaProxy.err(404, "empty seg");
                String head = new String(bytes, 0, Math.min(bytes.length, 10), "UTF-8");
                if (head.startsWith("#EXTM3U") && bytes.length < 2048) {
                    return ZakaProxy.err(502, "blocked seg");
                }
                String mime = "application/vnd.apple.mpegurl";
                if (!head.contains("EXTM3U")) {
                    mime = bytes.length <= 64 ? "application/octet-stream" : "video/mp2t";
                }
                return ZakaProxy.ok(mime, bytes);
            }
            return ZakaProxy.err(404, "bad type");
        }

        private static String fixUri(String line, String base) {
            Matcher m = Pattern.compile("URI=\"([^\"]+)\"").matcher(line);
            if (!m.find()) return line;
            String uri = m.group(1);
            if (uri.startsWith("http")) return line;
            String resolved = ZakaProxy.resolve(base, uri);
            JSONObject payload = new JSONObject();
            try {
                payload.put("u", resolved);
                resolved = ZakaProxy.url("jable", "seg", payload);
            } catch (Throwable ignored) {
            }
            return line.substring(0, m.start(1)) + resolved + line.substring(m.end(1));
        }

        private static Object[] follow(String url, Map<String, String> headers, int readTimeout) {
            HttpURLConnection conn = null;
            try {
                conn = (HttpURLConnection) new URL(url).openConnection();
                conn.setInstanceFollowRedirects(true);
                conn.setConnectTimeout(8000);
                conn.setReadTimeout(readTimeout);
                conn.setRequestProperty("User-Agent", headers.containsKey("User-Agent")
                        ? headers.get("User-Agent")
                        : "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
                if (headers.containsKey("Referer")) {
                    conn.setRequestProperty("Referer", headers.get("Referer"));
                }
                if (headers.containsKey("Origin")) {
                    conn.setRequestProperty("Origin", headers.get("Origin"));
                }
                conn.setRequestProperty("Accept", "*/*");
                int code = conn.getResponseCode();
                if (code < 200 || code >= 400) return null;
                InputStream in = conn.getInputStream();
                ByteArrayOutputStream buf = new ByteArrayOutputStream();
                byte[] chunk = new byte[8192];
                int n;
                while ((n = in.read(chunk)) > 0) buf.write(chunk, 0, n);
                in.close();
                String finalUrl = conn.getURL() != null ? conn.getURL().toString() : url;
                return new Object[]{finalUrl, buf.toByteArray()};
            } catch (Throwable th) {
                return null;
            } finally {
                if (conn != null) {
                    try { conn.disconnect(); } catch (Throwable ignored) {}
                }
            }
        }
    }

    String freshHls(String detailUrl) {
        String url = detailUrl == null ? "" : detailUrl.trim();
        if (url.length() < 8) return "";
        Object[] hit = JB.hlsCache.get(url);
        if (hit != null && System.currentTimeMillis() - ((Long) hit[0]).longValue() < 120000) {
            return (String) hit[1];
        }
        String hls = extractHls(fetch(url));
        if (hls.length() > 8) {
            JB.hlsCache.put(url, new Object[]{Long.valueOf(System.currentTimeMillis()), hls});
        }
        return hls;
    }

    private static String join(List<String> list, String sep) {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < list.size(); i++) {
            if (i > 0) sb.append(sep);
            sb.append(list.get(i));
        }
        return sb.toString();
    }

    private static String between(String str, String open, String close) {
        if (str == null) return "";
        int start = str.indexOf(open);
        if (start < 0) return "";
        start += open.length();
        int end = str.indexOf(close, start);
        if (end < 0) return "";
        return str.substring(start, end).trim();
    }

    private static String strip(String str) {
        return str == null ? ""
                : unesc(str.replaceAll("<[^>]+>", " ")).replaceAll("\\s+", " ").trim();
    }

    private static String unesc(String str) {
        return str == null ? "" : str
                .replace("&nbsp;", " ").replace("&amp;", "&")
                .replace("&lt;", "<").replace("&gt;", ">")
                .replace("&quot;", "\"").replace("&#39;", "'")
                .replace("&#x27;", "'").replace("&apos;", "'");
    }

    static String cleanTitle(String str) {
        String title = unesc(str == null ? "" : str).replaceAll("\\s+", " ").trim();
        for (String tail : TAILS) {
            if (title.length() > tail.length()
                    && title.toLowerCase().endsWith(tail.toLowerCase())) {
                title = title.substring(0, title.length() - tail.length()).trim();
            }
        }
        if (title.length() > 96) return title.substring(0, 96).trim() + "…";
        return title;
    }

    static String codeOf(String str) {
        if (str == null) return "";
        Matcher m = Pattern.compile("^\\s*([A-Za-z]{2,10}[-_]?\\d{2,6}(?:[-_]\\d{1,4})?)")
                .matcher(str);
        if (m.find()) return m.group(1).replace('_', '-').toUpperCase();
        Matcher m2 = Pattern.compile("([A-Za-z]{2,10}-\\d{2,6})").matcher(str);
        return m2.find() ? m2.group(1).toUpperCase() : "";
    }
}
