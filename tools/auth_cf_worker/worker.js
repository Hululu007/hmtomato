// 鉴权 CF 线路：托管同一鉴权帖原文（与仓内 auth/feed.txt 同格式）。
// 优先回源 GitHub 镜像（内容单一来源，只同步 auth/feed.txt 一处），
// 回源失败/格式不对时回落内嵌文本。内嵌文本须与 auth/feed.txt 同步更新
// （拉闸时两处：auth/feed.txt、本文件内嵌文本）。
const ORIGIN =
  'https://raw.githubusercontent.com/hoyittvggfh45/hmtomato/main/auth/feed.txt';

const EMBEDDED = `🔐鉴权
状态：正常
签名：0e8a277963a0f4955b630c0949dff0bb84c15c9cb55b265331b9eae1e631415b
签名2：b32c4f7af924c3c974fdaa109d7b5b8796907313f0b2c7a0f8f731c10743a290
签名3：125853244920f7ae668c78858530c306cfc1e5e75dde9a69be60033da9ba8125
`;

function looksValid(text) {
  return (
    text.trimStart().startsWith('🔐') &&
    /状态\s*[:：]\s*(正常|拉闸)/.test(text) &&
    /签名\s*\d?\s*[:：]\s*[0-9a-fA-F]{64}/.test(text)
  );
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname !== '/feed.txt') {
      return new Response('not found', { status: 404 });
    }
    let body = EMBEDDED;
    try {
      const res = await fetch(ORIGIN, {
        cf: { cacheTtl: 60, cacheEverything: true },
        signal: AbortSignal.timeout(5000),
      });
      if (res.ok) {
        const text = await res.text();
        if (looksValid(text)) body = text;
      }
    } catch (_) {
      // 回源失败用内嵌文本，不报错。
    }
    return new Response(body, {
      headers: {
        'content-type': 'text/plain; charset=utf-8',
        'cache-control': 'public, max-age=60',
      },
    });
  },
};
