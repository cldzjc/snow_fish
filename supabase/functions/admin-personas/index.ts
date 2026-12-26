// 管理员内容运营（水军）账号管理：创建 / 修改 / 删除人设账号。
//
// 为什么需要 Edge Function：人设账号必须是真实的 auth.users 行（entities.user_id
// 外键指向 auth.users），而创建 auth 用户需要 service_role（GoTrue Admin API），
// 这个密钥不能出现在前端。发布帖子/活动不需要走这里：直接调 SQL RPC
// `admin_persona_publish`（SECURITY DEFINER + 校验 is_admin）。
//
// 所有请求都先校验调用者是管理员；不是管理员直接 403。

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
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

async function hmacSha1(key: string, data: string): Promise<string> {
  const enc = new TextEncoder();
  const cryptoKey = await crypto.subtle.importKey(
    "raw",
    enc.encode(key),
    { name: "HMAC", hash: "SHA-1" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    cryptoKey,
    enc.encode(data),
  );
  return btoa(String.fromCharCode(...new Uint8Array(signature)));
}

type OssConfig = {
  bucket: string;
  region: string;
  accessKeyId: string;
  secret: string;
};

async function deleteOssObject(
  cfg: OssConfig,
  objectKey: string,
): Promise<boolean> {
  const expires = Math.floor(Date.now() / 1000) + 60;
  const canonical = `DELETE\n\n\n${expires}\n/${cfg.bucket}/${objectKey}`;
  const signature = await hmacSha1(cfg.secret, canonical);
  const url =
    `https://${cfg.bucket}.${cfg.region}.aliyuncs.com/${objectKey}` +
    `?OSSAccessKeyId=${encodeURIComponent(cfg.accessKeyId)}` +
    `&Expires=${expires}&Signature=${encodeURIComponent(signature)}`;
  try {
    const response = await fetch(url, { method: "DELETE" });
    return response.ok || response.status === 404;
  } catch {
    return false;
  }
}

function objectKeyFromUrl(url: string | null | undefined): string | null {
  const raw = (url ?? "").trim();
  if (!raw) return null;
  try {
    const parsed = new URL(raw);
    const key = decodeURIComponent(parsed.pathname.replace(/^\/+/, ""));
    return key.startsWith("snowfish/") && !key.includes("..") ? key : null;
  } catch {
    return null;
  }
}

function cleanText(value: unknown, max: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (!trimmed) return null;
  return trimmed.slice(0, max);
}

function cleanPhone(value: unknown): string | null | undefined {
  if (value === undefined || value === null) return undefined;
  const digits = String(value).replace(/\s+/g, "");
  if (!digits) return null;
  return /^1[3-9]\d{9}$/.test(digits) ? digits : null;
}

serve(async (req) => {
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

  const admin = createClient(supabaseUrl, serviceKey);
  const { data: callerProfile } = await admin
    .from("user_profiles")
    .select("role")
    .eq("id", authData.user.id)
    .maybeSingle();
  if (callerProfile?.role !== "admin") {
    return json({ error: "仅管理员可操作" }, 403);
  }

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Invalid JSON body" }, 400);
  }
  const action = String(body.action ?? "");

  // ------------------------------------------------------------
  // create：建 auth 内部账号 + user_profiles + personas
  // ------------------------------------------------------------
  if (action === "create") {
    const nickname = cleanText(body.nickname, 40);
    if (!nickname) return json({ error: "请填写水军昵称" }, 400);
    const phone = cleanPhone(body.contact_phone);
    if (phone === null && body.contact_phone) {
      return json({ error: "手机号格式不对，应为 11 位中国大陆手机号" }, 400);
    }
    const bio = cleanText(body.bio, 200);
    const avatarUrl = cleanText(body.avatar_url, 500);
    const backgroundUrl = cleanText(body.background_url, 500);
    const residentRegion = cleanText(body.resident_region, 120);
    const residentResort = cleanText(body.resident_resort, 120);

    const email = `persona-${crypto.randomUUID().slice(0, 8)}@persona.skneo.club`;
    // GoTrue 限制密码最长 72 字符；随机生成且不保存，这个账号永远不用于登录。
    const password = `${crypto.randomUUID().slice(0, 18)}-${crypto.randomUUID().slice(0, 18)}`;
    const { data: created, error: createError } = await admin.auth.admin
      .createUser({
        email,
        password,
        email_confirm: true,
        user_metadata: { display_name: nickname, persona: true },
      });
    if (createError || !created.user) {
      return json(
        { error: `创建账号失败：${createError?.message ?? "unknown"}` },
        500,
      );
    }
    const userId = created.user.id;

    try {
      const { error: profileError } = await admin.from("user_profiles").insert({
        id: userId,
        nickname,
        bio,
        avatar_url: avatarUrl,
        background_url: backgroundUrl,
        resident_region: residentRegion,
        resident_resort: residentResort,
      });
      if (profileError) throw profileError;

      const { data: persona, error: personaError } = await admin
        .from("personas")
        .insert({
          user_id: userId,
          nickname,
          bio,
          avatar_url: avatarUrl,
          background_url: backgroundUrl,
          resident_region: residentRegion,
          resident_resort: residentResort,
          contact_phone: phone ?? null,
          kind: "persona",
          is_active: true,
          created_by: authData.user.id,
        })
        .select()
        .single();
      if (personaError) throw personaError;

      if (phone) {
        const { error: phoneError } = await admin.from("user_contacts").upsert(
          {
            user_id: userId,
            phone,
            updated_at: new Date().toISOString(),
          },
          { onConflict: "user_id" },
        );
        if (phoneError) throw phoneError;
      }
      return json({ persona });
    } catch (error) {
      // 建号中途失败：把刚建的 auth 用户删掉，避免留下孤儿。
      await admin.auth.admin.deleteUser(userId).catch(() => {});
      return json({ error: `保存资料失败：${error}` }, 500);
    }
  }

  // ------------------------------------------------------------
  // update：改昵称/简介/头像/背景/地区/手机号/启用
  // ------------------------------------------------------------
  if (action === "update") {
    const personaId = String(body.persona_id ?? "").trim();
    if (!personaId) return json({ error: "persona_id required" }, 400);
    const nickname = cleanText(body.nickname, 40);
    if (!nickname) return json({ error: "请填写水军昵称" }, 400);
    const phone = cleanPhone(body.contact_phone);
    if (phone === null && body.contact_phone) {
      return json({ error: "手机号格式不对，应为 11 位中国大陆手机号" }, 400);
    }
    const bio = cleanText(body.bio, 200);
    const avatarUrl = cleanText(body.avatar_url, 500);
    const backgroundUrl = cleanText(body.background_url, 500);
    const residentRegion = cleanText(body.resident_region, 120);
    const residentResort = cleanText(body.resident_resort, 120);
    const isActive = body.is_active !== false;

    const { data: existing } = await admin
      .from("personas")
      .select("user_id, contact_phone")
      .eq("user_id", personaId)
      .maybeSingle();
    if (!existing) return json({ error: "水军账号不存在" }, 404);

    const updates = {
      nickname,
      bio,
      avatar_url: avatarUrl,
      background_url: backgroundUrl,
      resident_region: residentRegion,
      resident_resort: residentResort,
      contact_phone: phone === undefined ? existing.contact_phone : phone,
      is_active: isActive,
      updated_at: new Date().toISOString(),
    };

    const { data: persona, error: personaError } = await admin
      .from("personas")
      .update(updates)
      .eq("user_id", personaId)
      .select()
      .single();
    if (personaError) {
      return json({ error: `保存失败：${personaError.message}` }, 500);
    }

    const { error: profileError } = await admin
      .from("user_profiles")
      .update({
        nickname,
        bio,
        avatar_url: avatarUrl,
        background_url: backgroundUrl,
        resident_region: residentRegion,
        resident_resort: residentResort,
      })
      .eq("id", personaId);
    if (profileError) {
      return json({ error: `保存资料失败：${profileError.message}` }, 500);
    }

    if (phone !== undefined) {
      if (phone) {
        await admin.from("user_contacts").upsert(
          {
            user_id: personaId,
            phone,
            updated_at: new Date().toISOString(),
          },
          { onConflict: "user_id" },
        );
      } else {
        await admin.from("user_contacts").delete().eq("user_id", personaId);
      }
    }
    return json({ persona });
  }

  // ------------------------------------------------------------
  // delete：删水军所有帖子、媒体、OSS 对象，再删 auth 账号（级联 profile/personas）
  // ------------------------------------------------------------
  if (action === "delete") {
    const personaId = String(body.persona_id ?? "").trim();
    if (!personaId) return json({ error: "persona_id required" }, 400);
    const { data: existing } = await admin
      .from("personas")
      .select("user_id, avatar_url, background_url")
      .eq("user_id", personaId)
      .maybeSingle();
    if (!existing) return json({ error: "水军账号不存在" }, 404);

    const bucket = Deno.env.get("OSS_BUCKET");
    const region = Deno.env.get("OSS_REGION");
    const accessKeyId = Deno.env.get("OSS_ACCESS_KEY_ID");
    const secret = Deno.env.get("OSS_SECRET");
    const realSecret = secret ?? Deno.env.get("OSS_ACCESS_KEY_SECRET");
    const ossCfg: OssConfig | null =
      bucket && region && accessKeyId && realSecret
        ? { bucket, region, accessKeyId, secret: realSecret }
        : null;

    // 1) 删该水军帖子关联的 OSS 对象
    const { data: entityRows } = await admin
      .from("entities")
      .select("id")
      .eq("user_id", personaId);
    const entityIds = (entityRows ?? []).map((row) => String(row.id));
    if (ossCfg && entityIds.length > 0) {
      const { data: mediaRows } = await admin
        .from("media")
        .select("object_key, url")
        .in("entity_id", entityIds);
      for (const row of mediaRows ?? []) {
        const key = row.object_key || objectKeyFromUrl(row.url);
        if (key) await deleteOssObject(ossCfg, key);
      }
    }
    // 头像 / 背景也一起清（路径在管理员 avatar/cover 下，能 parse 才删）
    if (ossCfg) {
      const avatarKey = objectKeyFromUrl(existing.avatar_url);
      if (avatarKey) await deleteOssObject(ossCfg, avatarKey);
      const coverKey = objectKeyFromUrl(existing.background_url);
      if (coverKey) await deleteOssObject(ossCfg, coverKey);
    }

    // 2) 删数据库行（和 admin_reject_entity 同一套清理顺序）
    if (entityIds.length > 0) {
      await admin.from("interactions").delete().in("entity_id", entityIds);
      await admin.from("comments").delete().in("entity_id", entityIds);
      await admin.from("media").delete().in("entity_id", entityIds);
      await admin.from("entities").delete().in("id", entityIds);
    }
    await admin.from("notifications").delete().eq("actor_id", personaId);
    await admin.from("notifications").delete().eq("recipient_id", personaId);

    // 3) 删 auth 用户（级联 user_profiles、personas、user_contacts）
    const { error: deleteError } = await admin.auth.admin.deleteUser(personaId);
    if (deleteError) {
      return json({ error: `删除账号失败：${deleteError.message}` }, 500);
    }
    return json({ deleted: true, entities: entityIds.length });
  }

  return json({ error: `Unknown action: ${action}` }, 400);
});
