// 图片中转：给阿里云内容安全（图片审核）用的公开镜像。
//
// 阿里云内容安全在国内，下载不了香港 OSS 上的图片（返回 404 NOT_FOUND），
// 所以图片审核前先用这个函数把图从 OSS 取回来再返回给审核服务。
// 只允许 snowfish/ 目录下的对象（这些本来就是公开媒体），避免成为任意 URL 代理。
//
// 用法：GET /functions/v1/media-proxy?key=snowfish/<uid>/files/<name>.jpg

const PUBLIC_BASE = (Deno.env.get("MEDIA_PUBLIC_BASE") ?? "https://media.skneo.club")
  .replace(/\/+$/, "");

function isSafeKey(key: string): boolean {
  if (!key.startsWith("snowfish/")) return false;
  if (key.includes("..") || key.includes("\\") || key.includes("//")) return false;
  if (key.includes("?") || key.includes("#")) return false;
  return key.length > "snowfish/".length;
}

Deno.serve(async (req) => {
  if (req.method !== "GET" && req.method !== "HEAD") {
    return new Response("Method not allowed", { status: 405 });
  }
  const url = new URL(req.url);
  const key = decodeURIComponent(url.searchParams.get("key") ?? "").trim();
  if (!isSafeKey(key)) {
    return new Response("bad key", { status: 400 });
  }
  try {
    const upstream = await fetch(`${PUBLIC_BASE}/${key}`);
    if (!upstream.ok) return new Response("not found", { status: 404 });
    if (req.method === "HEAD") {
      return new Response(null, {
        status: 200,
        headers: {
          "content-type": upstream.headers.get("content-type") ?? "application/octet-stream",
          "cache-control": "public, max-age=600",
        },
      });
    }
    return new Response(upstream.body, {
      status: 200,
      headers: {
        "content-type": upstream.headers.get("content-type") ?? "application/octet-stream",
        "cache-control": "public, max-age=600",
      },
    });
  } catch (error) {
    return new Response(`upstream error: ${error}`, { status: 502 });
  }
});
