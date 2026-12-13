-- 顶部公告横幅 + 板块置顶内容展示
--
-- 两个功能互不依赖：
--   1. site_banners：管理员发的临时提醒，用户可叉掉（叉掉状态存在客户端本地）。
--   2. 板块置顶：复用 entities + media + pinned_* 字段，通过 pin_section 归属板块，
--      在对应板块首页顶部以大图卡片展示，点进去走现有帖子详情页。
--
-- 设计取舍：
--   * 置顶不新建表 —— 它本来就是帖子，另建一套会重复 media/审核/详情页的所有逻辑。
--   * 板块用独立的 text 列而不是从 circle_id 推导 —— 约约约不是圈，
--     从 entity_type 推导又会把「约拍置顶」和「约滑置顶」混在一起，
--     显式存一个板块 key 最省事也最好读。
--   * pin_section 为 null 表示「不是板块置顶」，置顶一旦取消就回到普通帖子。

-- =========================================================
-- 1. 修正 entities / media 的 RLS 白名单
-- =========================================================
-- 上一版加 activity_other 时漏了这两处，导致「约啥」根本插不进去。
-- 一次改干净，避免以后再加类型时再踩。
drop policy if exists entities_insert_self on public.entities;
create policy entities_insert_self on public.entities
  for insert with check (
    user_id = auth.uid()
    and entity_type in (
      'post','activity_ski','activity_photo','activity_food','activity_gear','activity_other'
    )
  );

drop policy if exists entities_update_owner on public.entities;
create policy entities_update_owner on public.entities
  for update using (user_id = auth.uid())
  with check (
    user_id = auth.uid()
    and entity_type in (
      'post','activity_ski','activity_photo','activity_food','activity_gear','activity_other'
    )
  );

drop policy if exists entities_update_admin on public.entities;
create policy entities_update_admin on public.entities
  for update using (is_admin())
  with check (
    is_admin()
    and entity_type in (
      'post','activity_ski','activity_photo','activity_food','activity_gear','activity_other'
    )
  );

drop policy if exists entities_select_visible_posts on public.entities;
create policy entities_select_visible_posts on public.entities
  for select using (
    entity_type in (
      'post','activity_ski','activity_photo','activity_food','activity_gear','activity_other'
    )
    and (
      moderation_status = 'visible'
      or user_id = auth.uid()
      or is_admin()
    )
  );

drop policy if exists media_insert_self on public.media;
create policy media_insert_self on public.media
  for insert with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.entities e
      where e.id = media.entity_id
        and e.user_id = auth.uid()
        and e.entity_type in (
          'post','activity_ski','activity_photo','activity_food','activity_gear','activity_other'
        )
    )
  );

-- =========================================================
-- 2. 板块置顶所需的列
-- =========================================================
alter table public.entities
  add column if not exists pin_section text,
  add column if not exists pin_order integer not null default 0;

comment on column public.entities.pin_section is
  '板块置顶归属：sk | activity | circle:<circleId>；null 表示不是板块置顶。';
comment on column public.entities.pin_order is
  '同一板块内的展示顺序，小的在前。';

create index if not exists entities_pin_section_idx
  on public.entities (pin_section, pin_order, pinned_at)
  where pinned_at is not null;

-- 老数据没有板块信息：按实体类型回填一次，界面上不会出现「置顶了但哪都不显示」。
update public.entities
set pin_section = case
    when entity_type = 'post' and circle_id is null then 'sk'
    when entity_type = 'post' and circle_id is not null then 'circle:' || circle_id
    else 'activity'
  end
where pinned_at is not null
  and pin_section is null;

-- =========================================================
-- 3. 置顶读接口
-- =========================================================
-- 返回大图卡片需要的全部信息：id / 标题 / 封面 / 顺序。
-- 封面取该帖子 sort_order 最小的图片；没有图时 cover_url 为 null，
-- 客户端画占位图（置顶要求封面必填，但历史数据和误操作都得兜住）。
create or replace function public.board_pins(p_section text)
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog, public
as $$
  with picked as (
    select e.id, e.title, e.pin_order, e.pinned_at
    from public.entities e
    where e.pin_section = p_section
      and e.pinned_at is not null
      and (e.pinned_until is null or e.pinned_until > now())
      and e.moderation_status = 'visible'
    order by e.pin_order asc, e.pinned_at desc
    limit 10
  ),
  cover as (
    select distinct on (m.entity_id) m.entity_id, m.url
    from public.media m
    where m.entity_id in (select id from picked)
      and m.media_type = 'image'
    order by m.entity_id, m.sort_order asc
  )
  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'title', p.title,
        'cover_url', c.url,
        'pin_order', p.pin_order
      )
      order by p.pin_order asc, p.pinned_at desc
    ),
    '[]'::jsonb
  )
  from picked p
  left join cover c on c.entity_id = p.id;
$$;

grant execute on function public.board_pins(text) to anon, authenticated;

-- =========================================================
-- 4. 置顶写接口（仅管理员）
-- =========================================================
-- 每板块上限 5 条：顶栏大图区再长就会把信息流挤到屏幕外。
create or replace function public.set_entity_pinned(
  p_entity_id uuid,
  p_pinned boolean,
  p_until timestamptz default null,
  p_section text default null,
  p_order integer default 0
) returns public.entities
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_entity public.entities;
  v_section text;
  v_count integer;
begin
  if not public.is_admin() then
    raise exception '仅管理员可以置顶内容';
  end if;

  if p_pinned then
    select * into v_entity from public.entities where id = p_entity_id;
    if not found then
      raise exception '内容不存在';
    end if;

    -- 没显式指定板块时按实体类型给个默认值，避免出现「置顶了但哪都不显示」。
    v_section := coalesce(
      nullif(btrim(p_section), ''),
      case
        when v_entity.entity_type = 'post' and v_entity.circle_id is null then 'sk'
        when v_entity.entity_type = 'post' then 'circle:' || v_entity.circle_id
        else 'activity'
      end
    );

    if p_until is not null and p_until <= now() then
      raise exception '置顶有效期必须晚于当前时间';
    end if;

    select count(*) into v_count
    from public.entities
    where pin_section = v_section
      and pinned_at is not null
      and id <> p_entity_id
      and (pinned_until is null or pinned_until > now());

    if v_count >= 5 then
      raise exception '这个板块已经有 5 条置顶了，先撤掉一条再置顶';
    end if;

    update public.entities
    set pinned_at = coalesce(pinned_at, now()),
        pinned_until = p_until,
        pinned_by = auth.uid(),
        pin_section = v_section,
        pin_order = p_order
    where id = p_entity_id
    returning * into v_entity;
  else
    update public.entities
    set pinned_at = null,
        pinned_until = null,
        pinned_by = null,
        pin_section = null,
        pin_order = 0
    where id = p_entity_id
    returning * into v_entity;
    if not found then
      raise exception '内容不存在';
    end if;
  end if;

  return v_entity;
end;
$$;

revoke all on function public.set_entity_pinned(uuid, boolean, timestamptz, text, integer) from public, anon;
grant execute on function public.set_entity_pinned(uuid, boolean, timestamptz, text, integer) to authenticated;

-- 旧的三参数版本已经没有调用方，留着会让 PostgREST 出现同名重载歧义。
drop function if exists public.set_entity_pinned(uuid, boolean, timestamptz);

-- 管理中心用的置顶列表：连作者昵称一起给，方便一眼看出置顶的是谁的帖子。
create or replace function public.admin_board_pins()
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
begin
  if not public.is_admin() then
    raise exception '仅管理员可以查看置顶管理';
  end if;
  return coalesce(
    (
      select jsonb_agg(row order by row->>'pin_section', (row->>'pin_order')::int)
      from (
        select jsonb_build_object(
                 'id', e.id,
                 'title', e.title,
                 'pin_section', e.pin_section,
                 'pin_order', e.pin_order,
                 'pinned_at', e.pinned_at,
                 'pinned_until', e.pinned_until,
                 'entity_type', e.entity_type,
                 'moderation_status', e.moderation_status,
                 'author_name', p.nickname,
                 'cover_url', (
                   select m.url from public.media m
                   where m.entity_id = e.id and m.media_type = 'image'
                   order by m.sort_order asc
                   limit 1
                 )
               ) as row
        from public.entities e
        left join public.user_profiles p on p.id = e.user_id
        where e.pinned_at is not null
      ) t
    ),
    '[]'::jsonb
  );
end;
$$;

revoke all on function public.admin_board_pins() from public, anon;
grant execute on function public.admin_board_pins() to authenticated;

-- =========================================================
-- 5. 信息流排除置顶
-- =========================================================
-- 置顶内容改由顶部大图区展示，再在信息流里出现一次就是重复。
create or replace function public.feed_page(
  p_limit integer default 20,
  p_offset integer default 0,
  p_circle_ids text[] default null
)
returns jsonb
language sql
stable
security invoker
set search_path = 'pg_catalog', 'public'
as $$
with picked as (
  select e.*
  from public.entities e
  where e.entity_type = 'post'
    and e.moderation_status = 'visible'
    and e.pin_section is null
    and (
      case
        when p_circle_ids is null then e.circle_id is null
        else e.circle_id = any(p_circle_ids)
      end
    )
  order by e.published_at desc
  limit p_limit
  offset p_offset
),
media_agg as (
  select m.entity_id, jsonb_agg(to_jsonb(m) order by m.sort_order) as media
  from public.media m
  where m.entity_id in (select id from picked)
  group by m.entity_id
),
author_agg as (
  select p.id, to_jsonb(p) as author
  from public.user_profiles p
  where p.id in (select user_id from picked)
),
counter_agg as (
  select c.target_id, c.like_count
  from public.interaction_counters c
  where c.target_type = 'entity'
    and c.target_id in (select id from picked)
),
liked_agg as (
  select distinct i.entity_id
  from public.interactions i
  where i.user_id = auth.uid()
    and i.target_type = 'entity'
    and i.interaction_type in ('like', 'blog_good', 'product_good')
    and i.entity_id in (select id from picked)
)
select coalesce(
  jsonb_agg(
    to_jsonb(t.row) || jsonb_build_object(
      'media', coalesce(t.media, '[]'::jsonb),
      'author', t.author,
      'like_count', coalesce(t.like_count, 0),
      'liked_by_me', (t.liked_id is not null)
    )
    order by t.published_at desc
  ),
  '[]'::jsonb
)
from (
  select
    pg as row,
    pg.published_at,
    ma.media,
    au.author,
    ca.like_count,
    lk.entity_id as liked_id
  from picked pg
  left join media_agg ma on ma.entity_id = pg.id
  left join author_agg au on au.id = pg.user_id
  left join counter_agg ca on ca.target_id = pg.id
  left join liked_agg lk on lk.entity_id = pg.id
) t;
$$;

grant execute on function public.feed_page(integer, integer, text[]) to anon, authenticated;

-- =========================================================
-- 6. 顶部公告横幅
-- =========================================================
create table if not exists public.site_banners (
  id uuid primary key default gen_random_uuid(),
  content text not null,
  is_active boolean not null default true,
  starts_at timestamptz not null default now(),
  expires_at timestamptz,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  constraint site_banners_content_len check (char_length(btrim(content)) between 1 and 200),
  constraint site_banners_window check (expires_at is null or expires_at > starts_at)
);

alter table public.site_banners enable row level security;

-- 普通用户只读「此刻真的在展示」的那一条；管理员能看到全部（含已撤回、未开始）。
drop policy if exists site_banners_select on public.site_banners;
create policy site_banners_select on public.site_banners
  for select using (
    is_admin()
    or (
      is_active
      and starts_at <= now()
      and (expires_at is null or expires_at > now())
    )
  );

drop policy if exists site_banners_insert_admin on public.site_banners;
create policy site_banners_insert_admin on public.site_banners
  for insert with check (is_admin());

drop policy if exists site_banners_update_admin on public.site_banners;
create policy site_banners_update_admin on public.site_banners
  for update using (is_admin()) with check (is_admin());

drop policy if exists site_banners_delete_admin on public.site_banners;
create policy site_banners_delete_admin on public.site_banners
  for delete using (is_admin());

-- 发布公告：同一时间只保留一条生效，旧的自动失效。
-- 放在函数里做，客户端没法绕过（直接 insert 会被上面的 RLS 拦住，
-- 而且是 is_admin 才能 insert，普通用户伪造不了）。
create or replace function public.admin_publish_banner(
  p_content text,
  p_starts_at timestamptz default now(),
  p_expires_at timestamptz default null
) returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_row public.site_banners;
  v_start timestamptz := coalesce(p_starts_at, now());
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

  update public.site_banners
  set is_active = false
  where is_active;

  insert into public.site_banners (content, is_active, starts_at, expires_at, created_by)
  values (btrim(p_content), true, v_start, p_expires_at, auth.uid())
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

revoke all on function public.admin_publish_banner(text, timestamptz, timestamptz) from public, anon;
grant execute on function public.admin_publish_banner(text, timestamptz, timestamptz) to authenticated;

-- 撤回：立即隐藏，但保留记录（谁在什么时候发过什么是运营需要回溯的）。
create or replace function public.admin_retract_banner(p_id uuid)
returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if not public.is_admin() then
    raise exception '仅管理员可以撤回公告';
  end if;
  update public.site_banners set is_active = false where id = p_id;
end;
$$;

revoke all on function public.admin_retract_banner(uuid) from public, anon;
grant execute on function public.admin_retract_banner(uuid) to authenticated;

-- 管理列表：带一个算好的 status 文案，客户端不用自己比时间。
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
