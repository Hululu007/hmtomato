package com.hongmeng.fanqie

import com.sun.net.httpserver.HttpServer
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.net.InetSocketAddress
import java.nio.charset.Charset

/// 2027-01「海阔规则站暂无内容」另两个根因的回归：
/// 1) 规则自带 Content-Type 时请求体必须按它发（老实现硬套
///    form-urlencoded，POST JSON 的规则到服务端就废了）；
/// 2) 老站 GBK 页面要按响应头字符集解（老实现硬按 UTF-8，
///    解出来全是乱码，正则一条都匹配不上）。
class QuickJSHttpTest {

    private lateinit var server: HttpServer
    private var port = 0

    private var seenContentType: String? = null
    private var seenBody: String = ""

    @Before
    fun setUp() {
        server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.createContext("/api") { exchange ->
            seenContentType = exchange.requestHeaders.getFirst("Content-Type")
            seenBody = exchange.requestBody.readBytes().toString(Charsets.UTF_8)
            val payload = """{"code":0,"list":["a","b"]}""".toByteArray(Charsets.UTF_8)
            exchange.responseHeaders.add("Content-Type", "application/json; charset=utf-8")
            exchange.sendResponseHeaders(200, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.createContext("/gbk") { exchange ->
            val html = "<html><body><a href=\"/v/1\">三上悠亚 作品</a></body></html>"
            val payload = html.toByteArray(Charset.forName("GBK"))
            exchange.responseHeaders.add("Content-Type", "text/html; charset=gbk")
            exchange.sendResponseHeaders(200, payload.size.toLong())
            exchange.responseBody.use { it.write(payload) }
        }
        server.start()
        port = server.address.port
    }

    @After
    fun tearDown() {
        server.stop(0)
    }

    private fun request(json: JSONObject): String = QuickJSBridge.requestJson(json.toString())

    @Test
    fun `POST 按规则声明的 Content-Type 发 JSON 体`() {
        val body = """{"app":"caoliu.io","page":1}"""
        val text = request(
            JSONObject()
                .put("url", "http://127.0.0.1:$port/api")
                .put("method", "POST")
                .put(
                    "headers",
                    JSONObject().put("Content-Type", "application/json"),
                )
                .put("body", body),
        )
        assertEquals("application/json", seenContentType)
        assertEquals(body, seenBody)
        assertEquals(0, JSONObject(text).getInt("code"))
    }

    @Test
    fun `没声明 Content-Type 时仍按表单发`() {
        val text = request(
            JSONObject()
                .put("url", "http://127.0.0.1:$port/api")
                .put("method", "POST")
                .put("body", "a=1&b=2"),
        )
        assertTrue(seenContentType.orEmpty().startsWith("application/x-www-form-urlencoded"))
        assertEquals("a=1&b=2", seenBody)
        assertTrue(text.contains("\"list\""))
    }

    @Test
    fun `GBK 页面按响应头字符集解码`() {
        val html = QuickJSBridge.fetch("http://127.0.0.1:$port/gbk").orEmpty()
        assertTrue("解出来是:$html", html.contains("三上悠亚 作品"))
    }
}
