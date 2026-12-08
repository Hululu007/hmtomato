package com.github.catvod.spider;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONObject;
public class ZakaProxy {
    public interface Handler { Object[] handle(JSONObject json, Map<String, String> map) throws Exception; }
    public static void register(String name, Handler handler) {}
    public static Object[] dispatch(Map<String, String> map) throws Exception { return null; }
    public static String url(String name, String type, JSONObject json) { return ""; }
    public static String str(Map<String, String> map, String key) { return map == null ? "" : String.valueOf(map.get(key)); }
    public static Map<String, String> headers(String... kv) {
        Map<String, String> m = new HashMap<String, String>();
        for (int i = 0; i + 1 < kv.length; i += 2) m.put(kv[i], kv[i + 1]);
        return m;
    }
    public static Object[] err(int code, String msg) { return new Object[]{code, "text/plain", msg}; }
    // Real jar signatures (baksmali-verified 2026-12-09): ok(String,String)
    // and ok(String,byte[]) only — an ok(String,Object) stub compiles to a
    // missing descriptor and proxy playback dies with NoSuchMethodError.
    public static Object[] ok(String mime, String body) { return new Object[]{200, mime, body}; }
    public static Object[] ok(String mime, byte[] body) { return new Object[]{200, mime, body}; }
    public static String resolve(String base, String rel) { return rel; }
}
