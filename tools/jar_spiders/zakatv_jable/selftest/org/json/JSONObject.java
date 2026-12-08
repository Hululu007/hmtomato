package org.json;
import java.util.LinkedHashMap;
import java.util.Map;
public class JSONObject {
    final Map<String,Object> map = new LinkedHashMap<String,Object>();
    public JSONObject() {}
    public JSONObject(String json) {
        // Minimal selftest parser: flat string fields only.
        java.util.regex.Matcher m = java.util.regex.Pattern
            .compile("\"([^\"]+)\"\\s*:\\s*\"([^\"]*)\"").matcher(json == null ? "" : json);
        while (m.find()) map.put(m.group(1), m.group(2));
    }
    public JSONObject put(String k, Object v) { map.put(k,v); return this; }
    public JSONObject put(String k, int v) { map.put(k,Integer.valueOf(v)); return this; }
    public String optString(String k) { Object v=map.get(k); return v==null?"":String.valueOf(v); }
    public String optString(String k, String def) { Object v=map.get(k); return v==null?def:String.valueOf(v); }
    public Object opt(String k) { return map.get(k); }
    public boolean optBoolean(String k) { Object v=map.get(k); return v instanceof Boolean && (Boolean)v; }
    static String quote(String s) {
        StringBuilder b=new StringBuilder("\"");
        for(int i=0;i<s.length();i++){char c=s.charAt(i);
            if(c=='"'||c=='\\') b.append('\\').append(c);
            else if(c=='\n') b.append("\\n");
            else if(c=='\r') b.append("\\r");
            else if(c=='\t') b.append("\\t");
            else b.append(c);}
        return b.append('"').toString();
    }
    static String value(Object v) {
        if(v==null) return "null";
        if(v instanceof Number || v instanceof Boolean) return String.valueOf(v);
        if(v instanceof JSONObject || v instanceof JSONArray) return v.toString();
        return quote(String.valueOf(v));
    }
    public String toString() {
        StringBuilder b=new StringBuilder("{"); boolean first=true;
        for(Map.Entry<String,Object> e:map.entrySet()){
            if(!first)b.append(','); first=false;
            b.append(quote(e.getKey())).append(':').append(value(e.getValue()));}
        return b.append('}').toString();
    }
}
