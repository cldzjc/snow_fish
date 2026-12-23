// 内容审核：文字走 TextModerationPlus，图片走 ImageModeration（阿里云内容安全增强版）
//
// 三个入口，按 body 里的字段区分：
//   1. { entity_id }   帖子自动审核 —— 能过 → visible；过不了 / 接口不可用 → pending 转人工
//   2. { text }        纯文字审核（评论）—— 只返回 verdict，不写库
//   3. { image_url }   头像 / 背景图审核 —— 只返回 verdict，不写库
//
// 设计要点：
// - 由服务端读内容、调审核、写结论，客户端既看不到也改不了审核结果。
// - 含视频的帖子不调 API：视频审核纯异步且按帧计费，本项目的规则是人工审。
// - 机审不再产生 hidden：拿不准的一律 pending 交给人，人工不通过时直接删除内容。
// - 审核接口完全不可用时也转 pending（不再自动放行）——宁可让人看一眼，也不让坏内容直接公开。

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

const TEXT_SERVICE = "ugc_moderation_byllm_pro";
const IMAGE_SERVICE = "postImageCheckByVL";
const API_VERSION = "2022-03-02";

type Verdict = "pass" | "review" | "block";

function hex(buffer: ArrayBuffer): string {
  return Array.from(new Uint8Array(buffer))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(text),
  );
  return hex(digest);
}

async function hmacSha256Hex(key: string, text: string): Promise<string> {
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(key),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    cryptoKey,
    new TextEncoder().encode(text),
  );
  return hex(signature);
}

/// 阿里云 ACS3-HMAC-SHA256 签名。
async function signRequest(
  action: string,
  body: string,
  accessKeyId: string,
  accessKeySecret: string,
  endpoint: string,
): Promise<Headers> {
  const date = new Date().toISOString().replace(/\.\d{3}Z$/, "Z");
  const nonce = crypto.randomUUID();
  const contentSha256 = await sha256Hex(body);

  const headers: Record<string, string> = {
    host: endpoint,
    "x-acs-action": action,
    "x-acs-version": API_VERSION,
    "x-acs-date": date,
    "x-acs-signature-nonce": nonce,
    "x-acs-content-sha256": contentSha256,
  };
  const signedHeaders = Object.keys(headers).sort().join(";");
  const canonicalHeaders = Object.keys(headers)
    .sort()
    .map((name) => `${name}:${headers[name].trim()}`)
    .join("\n");

  const canonicalRequest = [
    "POST",
    "/",
    "",
    canonicalHeaders,
    "",
    signedHeaders,
    contentSha256,
  ].join("\n");

  const stringToSign = `ACS3-HMAC-SHA256\n${await sha256Hex(canonicalRequest)}`;
  const signature = await hmacSha256Hex(accessKeySecret, stringToSign);

  const result = new Headers();
  for (const [name, value] of Object.entries(headers)) {
    if (name !== "host") result.set(name, value);
  }
  result.set(
    "authorization",
    `ACS3-HMAC-SHA256 Credential=${accessKeyId},SignedHeaders=${signedHeaders},Signature=${signature}`,
  );
  result.set("content-type", "application/json");
  return result;
}

async function callGreen(
  action: string,
  payload: unknown,
): Promise<{ ok: boolean; data: any; error?: string }> {
  const accessKeyId = Deno.env.get("ALIYUN_ACCESS_KEY_ID");
  const accessKeySecret = Deno.env.get("ALIYUN_ACCESS_KEY_SECRET");
  const endpoint = Deno.env.get("GREEN_ENDPOINT");
  if (!accessKeyId || !accessKeySecret || !endpoint) {
    return {
      ok: false,
      data: null,
      error:
        "内容审核密钥未配置（ALIYUN_ACCESS_KEY_ID / ALIYUN_ACCESS_KEY_SECRET / GREEN_ENDPOINT）",
    };
  }

  const body = JSON.stringify(payload);
  const headers = await signRequest(
    action,
    body,
    accessKeyId,
    accessKeySecret,
    endpoint,
  );

  try {
    const response = await fetch(`https://${endpoint}/`, {
      method: "POST",
      headers,
      body,
    });
    const text = await response.text();
    let parsed: any = null;
    try {
      parsed = JSON.parse(text);
    } catch {
      return {
        ok: false,
        data: null,
        error: `响应不是 JSON: ${text.slice(0, 200)}`,
      };
    }
    if (!response.ok) {
      return {
        ok: false,
        data: parsed,
        error: `${parsed?.Code ?? response.status}: ${
          parsed?.Message ?? text.slice(0, 200)
        }`,
      };
    }
    // 阿里云业务错误（权限不足 / 服务未开通等）用 HTTP 200 + Code 返回，
    // 只看 response.ok 会把它们当成通过，必须额外判 Code。
    const code = String(parsed?.Code ?? "");
    if (code !== "" && code !== "200") {
      return {
        ok: false,
        data: parsed,
        error: `${code}: ${parsed?.Message ?? "unknown"}`,
      };
    }
    return { ok: true, data: parsed };
  } catch (error) {
    return { ok: false, data: null, error: `请求失败: ${error}` };
  }
}

function toVerdict(riskLevel: string | undefined): Verdict {
  const level = (riskLevel ?? "").toLowerCase();
  if (level === "high") return "block";
  if (level === "medium") return "review";
  return "pass";
}

// 只拦「严重」类别：色情 / 暴力暴恐 / 政治敏感 / 违禁 / 赌博毒品。
// 引流广告（pt_to_contact、pt_to_sites、ad_*）按产品要求放行——
// 目前还没有私信功能，引流危害有限，先把人留住更重要。
const SERIOUS_LABEL_HINTS = [
  "porn",
  "sexual",
  "politic",
  "violen",
  "terror",
  "contraband",
  "drug",
  "gambling",
  "illegal",
  "religion",
];

// 辱骂、不良场景之类：不直接封，交给人工看一眼。
const REVIEW_LABEL_HINTS = ["abuse", "profanity", "harassment", "inappropriate"];

function decide(labels: string[], riskLevel: string | undefined): Verdict {
  const lower = labels.map((item) => (item ?? "").toLowerCase());
  const level = (riskLevel ?? "").toLowerCase();
  // 阿里云官方建议：低风险内容日常应与「未检测到风险」一样处理，直接放行。
  // 实测「疑似擦边低俗」(sexual_suggestive_rude) 常被标成低风险，之前按关键字
  // 命中 sexual 判成 block，导致「这家店好吃吗」这种正常内容进人工审核。
  if (level === "low" || level === "none") return "pass";
  if (lower.some((label) => SERIOUS_LABEL_HINTS.some((h) => label.includes(h)))) {
    return "block";
  }
  if (lower.some((label) => REVIEW_LABEL_HINTS.some((h) => label.includes(h)))) {
    return "review";
  }
  // 有标签但都不在名单里（典型是引流广告）→ 放行
  if (lower.some((label) => label && label !== "nonlabel")) {
    return "pass";
  }
  // 没有可用标签时退回风险等级判断
  return toVerdict(riskLevel);
}

/// 阿里云内容安全在国内，拉不到香港 OSS 的区域域名（实测返回 download error）。
/// 改用传输加速域名：同一对象、同一个 bucket，只是走加速链路。
/// 加速没开通时这里会返回 400，落到「转人工」，不会误放行。
///
/// 媒体已经切到自定义域名 media.skneo.club，先把它映射回该 Bucket 的加速域名。
function toAccelerateHost(url: string): string {
  if (Deno.env.get("GREEN_IMAGE_NO_ACCELERATE") === "1") return url;
  const customBase = (Deno.env.get("MEDIA_PUBLIC_BASE") ?? "").replace(/\/+$/, "");
  const bucket = Deno.env.get("OSS_BUCKET") ?? "snow-fish-media";
  let mapped = url;
  if (customBase && mapped.startsWith(`${customBase}/`)) {
    mapped = mapped.replace(
      customBase,
      `https://${bucket}.oss-accelerate.aliyuncs.com`,
    );
  } else {
    mapped = mapped.replace(
      /^https?:\/\/media\.skneo\.club\//i,
      `https://${bucket}.oss-accelerate.aliyuncs.com/`,
    );
  }
  return mapped.replace(
    /^https?:\/\/([a-z0-9-]+)\.oss-[a-z0-9-]+\.aliyuncs\.com\//i,
    "https://$1.oss-accelerate.aliyuncs.com/",
  );
}

function worst(verdicts: Verdict[]): Verdict {
  if (verdicts.includes("block")) return "block";
  if (verdicts.includes("review")) return "review";
  return "pass";
}

async function moderateText(
  text: string,
): Promise<{ verdict: Verdict; label?: string; words?: string; error?: string }> {
  if (!text.trim()) return { verdict: "pass" };
  const result = await callGreen("TextModerationPlus", {
    Service: TEXT_SERVICE,
    ServiceParameters: { content: text.slice(0, 10000) },
  });
  if (!result.ok) return { verdict: "review", error: result.error };
  const data = result.data?.Data ?? {};
  const results = Array.isArray(data.Result) ? data.Result : [];
  return {
    verdict: decide(
      results.map((item: any) => String(item?.Label ?? "")),
      data.RiskLevel,
    ),
    label: results[0]?.Label,
    words: results[0]?.RiskWords,
  };
}

/// 图片审核要求图片能被阿里云内容安全从公网下载。
///
/// 实测内容安全（国内）下载不了香港 OSS：区域域名和 media.skneo.club 都返回
/// 404 NOT_FOUND，传输加速域名在 Bucket 没开传输加速时返回 401。
/// 所以默认走我们自己的 media-proxy 中转（Supabase 函数，公开可访问），
/// 其它地址作为候选兜底，哪个能下载到就用哪个：
///   1. media-proxy 中转（阿里云境内能访问）
///   2. 原始地址（media.skneo.club，直连 OSS 香港）
///   3. 传输加速域名（Bucket 开了传输加速时最快）
///   4. 区域域名（oss-cn-hongkong 默认域名）
function objectKeyOf(url: string): string | null {
  try {
    const parsed = new URL(url);
    const key = decodeURIComponent(parsed.pathname.replace(/^\/+/, ""));
    return key.startsWith("snowfish/") && !key.includes("..") ? key : null;
  } catch {
    return null;
  }
}

function imageUrlCandidates(url: string): string[] {
  const bucket = Deno.env.get("OSS_BUCKET") ?? "snow-fish-media";
  const customBase = (Deno.env.get("MEDIA_PUBLIC_BASE") ?? "").replace(/\/+$/, "");
  const candidates: string[] = [];
  const push = (value: string) => {
    if (value && !candidates.includes(value)) candidates.push(value);
  };
  const supabaseUrl = (Deno.env.get("SUPABASE_URL") ?? "").replace(/\/+$/, "");
  const key = objectKeyOf(url);
  if (supabaseUrl && key) {
    push(
      `${supabaseUrl}/functions/v1/media-proxy?key=${encodeURIComponent(key)}`,
    );
  }
  push(url);
  if (Deno.env.get("GREEN_IMAGE_NO_ACCELERATE") !== "1") {
    push(toAccelerateHost(url));
  }
  if (customBase && url.startsWith(`${customBase}/`)) {
    push(
      url.replace(
        customBase,
        `https://${bucket}.oss-cn-hongkong.aliyuncs.com`,
      ),
    );
  }
  push(
    url.replace(
      /^https?:\/\/media\.skneo\.club\//i,
      `https://${bucket}.oss-cn-hongkong.aliyuncs.com/`,
    ),
  );
  return candidates;
}

async function moderateImage(
  url: string,
): Promise<{ verdict: Verdict; label?: string; error?: string }> {
  let lastError: string | undefined;
  for (const candidate of imageUrlCandidates(url)) {
    const result = await callGreen("ImageModeration", {
      Service: IMAGE_SERVICE,
      ServiceParameters: { imageUrl: candidate },
    });
    if (!result.ok) {
      lastError = result.error;
      console.error(
        "[moderate-content] ImageModeration 失败:",
        candidate,
        result.error,
      );
      continue;
    }
    const data = result.data?.Data ?? {};
    const results = Array.isArray(data.Result) ? data.Result : [];
    console.log("[moderate-content] ImageModeration 成功:", candidate);
    return {
      verdict: decide(
        results.map((item: any) => String(item?.Label ?? "")),
        data.RiskLevel,
      ),
      label: results[0]?.Label,
    };
  }
  return { verdict: "review", error: lastError ?? "ImageModeration failed" };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceKey) {
    return json({ error: "Supabase secrets are not configured" }, 500);
  }

  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "Authentication required" }, 401);
  const authClient = createClient(supabaseUrl, anonKey);
  const { data: authData, error: authError } = await authClient.auth.getUser(
    token,
  );
  if (authError || !authData.user) {
    return json({ error: "Invalid session" }, 401);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }

  // ---------------------------------------------------------------
  // 入口 2：纯文字审核（评论 / 回复）。不写库，由调用方决定怎么处理。
  // ---------------------------------------------------------------
  if (typeof body.text === "string") {
    const result = await moderateText(body.text.slice(0, 10000));
    return json({
      verdict: result.verdict,
      label: result.label ?? null,
      words: result.words ?? null,
      error: result.error ?? null,
    });
  }

  // ---------------------------------------------------------------
  // 入口 3：头像 / 背景图审核。只允许审自己目录下的图，避免被当成任意 URL 代理。
  // ---------------------------------------------------------------
  if (typeof body.image_url === "string") {
    const url = body.image_url.trim();
    const base = (Deno.env.get("MEDIA_PUBLIC_BASE") ?? "https://media.skneo.club")
      .replace(/\/+$/, "");
    const bucket = Deno.env.get("OSS_BUCKET") ?? "snow-fish-media";
    const prefixes = [
      `${base}/snowfish/${authData.user.id}/avatar/`,
      `${base}/snowfish/${authData.user.id}/cover/`,
      `https://${bucket}.oss-cn-hongkong.aliyuncs.com/snowfish/${authData.user.id}/avatar/`,
      `https://${bucket}.oss-cn-hongkong.aliyuncs.com/snowfish/${authData.user.id}/cover/`,
    ];
    if (!prefixes.some((prefix) => url.startsWith(prefix))) {
      return json({ error: "Unsupported image url" }, 400);
    }
    const result = await moderateImage(url);
    return json({
      verdict: result.verdict,
      label: result.label ?? null,
      error: result.error ?? null,
    });
  }

  // ---------------------------------------------------------------
  // 入口 1：帖子自动审核（读库 → 调审核 → 写结论）。
  // ---------------------------------------------------------------
  const entityId = typeof body.entity_id === "string" ? body.entity_id.trim() : "";
  if (!entityId) return json({ error: "entity_id required" }, 400);

  const admin = createClient(supabaseUrl, serviceKey);

  const { data: entity } = await admin
    .from("entities")
    .select("id, user_id, title, content, entity_type")
    .eq("id", entityId)
    .maybeSingle();
  if (!entity) return json({ error: "内容不存在" }, 404);
  if (entity.user_id !== authData.user.id) {
    return json({ error: "只能审核自己的内容" }, 403);
  }

  const { data: mediaRows } = await admin
    .from("media")
    .select("url, media_type")
    .eq("entity_id", entityId);

  const media = (mediaRows ?? []) as { url: string; media_type: string }[];

  if (media.some((item) => item.media_type === "video")) {
    await admin
      .from("entities")
      .update({
        moderation_status: "pending",
        moderation_reason: "含视频，等待人工审核",
      })
      .eq("id", entityId);
    return json({ status: "pending", reason: "video" });
  }

  const verdicts: Verdict[] = [];
  const details: Record<string, unknown>[] = [];
  const errors: string[] = [];
  let calls = 0;
  let succeeded = 0;

  const textResult = await moderateText(
    `${entity.title ?? ""}\n${entity.content ?? ""}`,
  );
  calls += 1;
  if (textResult.error === undefined) {
    succeeded += 1;
  } else {
    errors.push(`文字 ${textResult.error}`);
  }
  verdicts.push(textResult.verdict);
  if (textResult.verdict !== "pass") {
    details.push({ kind: "text", ...textResult });
  }

  for (const item of media) {
    if (item.media_type !== "image") continue;
    const imageResult = await moderateImage(item.url);
    calls += 1;
    if (imageResult.error === undefined) {
      succeeded += 1;
    } else {
      errors.push(`图片 ${imageResult.error}`);
    }
    verdicts.push(imageResult.verdict);
    if (imageResult.verdict !== "pass") {
      details.push({ kind: "image", url: item.url, ...imageResult });
    }
  }

  const finalVerdict = worst(verdicts);

  // 只有「机器确认无风险」才直接公开；其余一律 pending 转人工。
  // 审核接口完全不可用时也转人工，不再自动放行。
  let status: string;
  let reason: string | null;
  if (calls > 0 && succeeded === 0) {
    status = "pending";
    reason = `等待人工复核（审核接口不可用：${errors[0]}）`.slice(0, 200);
  } else if (finalVerdict === "pass") {
    status = "visible";
    reason = errors.length > 0
      ? `已放行（部分接口异常：${errors[0]}）`.slice(0, 200)
      : null;
  } else {
    status = "pending";
    reason = finalVerdict === "block" ? "机审疑似违规，等待人工复核" : "需要人工复核";
  }

  // 每次审核落一条日志，出问题能直接从函数日志看到是哪张图 / 哪段文字没过。
  console.log(
    "[moderate-content] entity",
    entityId,
    "status=",
    status,
    "verdict=",
    finalVerdict,
    "reason=",
    reason,
    "errors=",
    JSON.stringify(errors),
  );

  await admin
    .from("entities")
    .update({ moderation_status: status, moderation_reason: reason })
    .eq("id", entityId);

  return json({ status, verdict: finalVerdict, details, errors });
});
