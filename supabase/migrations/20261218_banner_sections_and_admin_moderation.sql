-- 公告横幅支持选择展示板块 + 管理员就地删除评论
--
-- 一、公告横幅：
--   * 以前一条公告三个板块（sk社区 / ?圈 / 约约约）都能看到，没法只发给某一个板块。
--   * 新增 sections text[]：管理员发布时勾选要展示的板块，客户端按板块过滤。
--   * 历史数据默认给「三个板块都投」，保持原有效果不变。
--   * 仍然保持「同一时间只有一条生效公告」的规则。
--
-- 二、管理员就地删除评论：
--   * comments 的 RLS 只允许作者本人删，管理员在帖子详情里没有入口。
--   * 走 SECURITY DEFINER 函数：权限在库里校验，记 moderation_actions，
--     通知作者，连带删除这条评论的回复与评论点赞。

-- =========================================================
-- 1. site_banners 增加 sections
-- =========================================================
alter table public.site_banners
  add column if not exists sections text[] not null
  default array['sk', 'circle', 'activity'];

alter table public.site_banners
  drop constraint if exists site_banners_sections_valid;
alter table public.site_banners
  add constraint site_banners_sections_valid check (
    cardinality(sections) between 1 and 3
    and sections <@ array['sk', 'circle', 'activity']::text[]
  );

-- 发布公告：加 p_sections，旧的自动失效。
drop function if exists public.admin_publish_banner(text, timestamptz, timestamptz);
create or replace function public.admin_publish_banner(
  p_content text,
  p_starts_at timestamptz default now(),
  p_expires_at timestamptz default null,
  p_sections text[] default array['sk', 'circle', 'activity']
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_row public.site_banners;
  v_start timestamptz := coalesce(p_starts_at, now());
  v_sections text[];
begin
  if not public.is_admin() then
    raise exception '仅管理员可以发布公告';
  end if;
  if btrim(coalesce(p_content, '')) = '' then
    raise exception '公告内容不能为空';
  end if;
  if p_expires_at is not null and p_expires_at <= v_start then
    raise exception '结束时间需要晚于开始时间';
  end if;

  select coalesce(array_agg(distinct s order by s), array[]::text[])
    into v_sections
    from unnest(coalesce(p_sections, array[]::text[])) as s
   where s in ('sk', 'circle', 'activity');
  if cardinality(v_sections) = 0 then
    raise exception '至少选择一个展示板块';
  end if;

  update public.site_banners
  set is_active = false
  where is_active;

  insert into public.site_banners (
    content, is_active, starts_at, expires_at, created_by, sections
  ) values (
    btrim(p_content), true, v_start, p_expires_at, auth.uid(), v_sections
  )
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.admin_publish_banner(text, timestamptz, timestamptz, text[]) from public, anon;
grant execute on function public.admin_publish_banner(text, timestamptz, timestamptz, text[]) to authenticated;

-- 管理列表带回 sections。
create or replace function public.admin_list_banners(p_limit integer default 20)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if not public.is_admin() then
    raise exception '仅管理员可以查看公告列表';
  end if;
  return coalesce(
    (
      select jsonb_agg(row order by row->>'created_at' desc)
      from (
        select jsonb_build_object(
                 'id', b.id,
                 'content', b.content,
                 'is_active', b.is_active,
                 'starts_at', b.starts_at,
                 'expires_at', b.expires_at,
                 'created_at', b.created_at,
                 'sections', to_jsonb(b.sections),
                 'status', case
                   when not b.is_active then 'retracted'
                   when b.starts_at > now() then 'scheduled'
                   when b.expires_at is not null and b.expires_at <= now() then 'expired'
                   else 'live'
                 end
               ) as row
        from public.site_banners b
        order by b.created_at desc
        limit greatest(1, least(p_limit, 100))
      ) t
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.admin_list_banners(integer) from public, anon;
grant execute on function public.admin_list_banners(integer) to authenticated;

-- =========================================================
-- 2. 管理员就地删除评论
-- =========================================================
create or replace function public.admin_delete_comment(
  p_comment_id uuid,
  p_note text default null
) returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_comment public.comments;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not public.is_admin() then
    raise exception '仅管理员可以删除评论' using errcode = 'insufficient_privilege';
  end if;

  select * into v_comment from public.comments where id = p_comment_id;
  if not found then
    raise exception '评论不存在' using errcode = 'no_data_found';
  end if;

  insert into public.moderation_actions (
    moderator_id, action_type, target_type, target_id, reason
  ) values (
    auth.uid(), 'remove_content', 'comment', p_comment_id, v_note
  );

  if v_comment.user_id is not null and v_comment.user_id <> auth.uid() then
    insert into public.notifications (
      recipient_id, actor_id, notification_type, title, body
    ) values (
      v_comment.user_id, auth.uid(), 'content_moderated',
      '评论已被删除',
      coalesce(v_note, '你的一条评论不符合社区规范，已被删除。')
    );
  end if;

  -- 评论点赞也存在 interactions 里（target_type = comment，entity_id = 评论 id）。
  delete from public.interactions
   where target_type = 'comment'
     and entity_id in (
       select c.id from public.comments c
        where c.id = p_comment_id or c.parent_id = p_comment_id
     );

  delete from public.comments where parent_id = p_comment_id;
  delete from public.comments where id = p_comment_id;
end;
$$;

revoke all on function public.admin_delete_comment(uuid, text) from public, anon;
grant execute on function public.admin_delete_comment(uuid, text) to authenticated;
