package com.github.catvod.spider;
import java.util.HashMap;
import java.util.Map;
public class ZakaHttp {
    public static Map<String, String> hdr(String... kv) {
        Map<String, String> m = new HashMap<String, String>();
        for (int i = 0; i + 1 < kv.length; i += 2) m.put(kv[i], kv[i + 1]);
        return m;
    }
    public static String get(String url, Map<String, String> headers, String referer, int timeoutMs) { return ""; }
    public static String origin(String url) { return url; }
    public static String enc(String s) { return s; }
}
