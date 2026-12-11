-- 首屏信息流合并查询：一次往返拿到 帖子 + 媒体 + 作者 + 点赞数 + 我是否点过赞
--
-- 背景：原来首屏要打 4 个请求，而且分两层：
--   第一层 entities（帖子 + 置顶）
--   第二层 user_profiles（作者）和 interaction_counters / interactions（点赞）
-- 第二层必须等第一层回来才知道要查哪些 id，形成「请求瀑布」。
-- 实测每一层约 200ms，加上国内到 Cloudflare 的 TLS 握手，首屏光这一串就 1s 以上。
--
-- 现在二层合并成一次 RPC，瀑布只剩一层。
--
-- security invoker：以调用者身份执行，entities / media / user_profiles 的 RLS 照旧生效，
-- 可见性规则和原来的客户端查询完全一致（两者的 select 策略都是公开读 + 媒体跟随父实体）。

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
