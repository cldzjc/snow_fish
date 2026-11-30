// 内容审核：文字走 TextModerationPlus，图片走 ImageModeration（阿里云内容安全增强版）
//
// 设计要点：
// 1. 由服务端读内容、调审核、写结论，客户端既看不到也改不了审核结果。
// 2. 含视频的内容不调 API —— 视频审核纯异步且按帧计费，本项目的规则是人工审。
// 3. 机器判定为可疑时留在 pending 交给人工；但如果整条审核链路不可用
//    （没配密钥、权限不足、服务未开通），则放行并在 moderation_reason 留痕，
//    避免一次配置失误让全站新内容都发不出去。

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
function toAccelerateHost(url: string): string {
  if (Deno.env.get("GREEN_IMAGE_NO_ACCELERATE") === "1") return url;
  // 自定义媒体域名解析到的还是同一个 Bucket，先换回该 Bucket 的加速域名。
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

async function moderateImage(
  url: string,
): Promise<{ verdict: Verdict; label?: string; error?: string }> {
  const result = await callGreen("ImageModeration", {
    Service: IMAGE_SERVICE,
    ServiceParameters: { imageUrl: toAccelerateHost(url) },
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
  };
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

  let body: { entity_id?: string };
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }
  const entityId = (body.entity_id ?? "").trim();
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

  // 审核接口完全不可用时放行并留痕：一次配置失误不应该让全站新内容都卡住。
  // 只要接口可用，就严格按机器结论走。
  let status: string;
  let reason: string | null;
  if (calls > 0 && succeeded === 0) {
    status = "visible";
    reason = `已放行（审核接口不可用：${errors[0]}）`.slice(0, 200);
  } else if (finalVerdict === "pass") {
    status = "visible";
    reason = errors.length > 0
      ? `已放行（部分接口异常：${errors[0]}）`.slice(0, 200)
      : null;
  } else if (finalVerdict === "block") {
    status = "hidden";
    reason = "命中内容安全规则";
  } else {
    status = "pending";
    reason = "需要人工复核";
  }

  await admin
    .from("entities")
    .update({ moderation_status: status, moderation_reason: reason })
    .eq("id", entityId);

  return json({ status, verdict: finalVerdict, details, errors });
});
