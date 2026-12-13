-- 消息中心：分类、去重、评论点赞通知、聚合分页查询
--
-- 现状（改之前）：
--   * notifications 表已存在，字段够用（recipient_id / actor_id / notification_type /
--     title / body / entity_id / comment_id / read_at / created_at）。
--   * RLS 已经正确：只能读自己的、只能改自己的已读状态，且没有 INSERT 策略，
--     所以消息只能由 SECURITY DEFINER 的触发器写入，客户端伪造不了。
--   * entities 点赞、评论/回复已有触发器会写通知。
--
-- 这次补三件事：
--   1. 分类：加 notification_category 列，由触发器从 notification_type 推导，
--      这样按分类筛选和统计未读都能走索引，不用客户端遍历。
--   2. 去重 + 撤回：同一个人对同一目标的点赞只留一条；
--      取消点赞时把「还没读」的那条删掉，避免出现「X 赞了你」但实际已经取消。
--   3. 评论点赞：之前完全没有通知，现在补上。
-- 另外加一个聚合分页查询，把「A、B 等 18 人赞了你的帖子」在数据库侧就算好，
-- 顺带带回作者头像、帖子标题封面和评论摘要，避免列表逐条打请求。

-- =========================================================
-- 1. 分类列
-- =========================================================
alter table public.notifications
  add column if not exists notification_category text;

comment on column public.notifications.notification_category is
  '消息分类：interaction（互动）/ official（官方）/ system（系统）。由 notification_type 推导。';

create or replace function public.notification_category_of(p_type text)
returns text
language sql
immutable
as $$
  select case
    when p_type in (
      'like', 'comment', 'reply', 'comment_like',
      'activity_request', 'activity_accepted'
    ) then 'interaction'
    when p_type like 'official\_%' then 'official'
    else 'system'
  end;
$$;

update public.notifications
set notification_category = public.notification_category_of(notification_type)
where notification_category is null;

alter table public.notifications
  alter column notification_category set default 'system';

-- 每次插入/改类型都重算，业务代码不需要记住分类规则。
create or replace function public.set_notification_category()
returns trigger
language plpgsql
as $$
begin
  new.notification_category := public.notification_category_of(new.notification_type);
  return new;
end;
$$;

drop trigger if exists trig_set_notification_category on public.notifications;
create trigger trig_set_notification_category
  before insert or update of notification_type on public.notifications
  for each row execute function public.set_notification_category();

-- 常用查询：列表按时间倒序、未读计数、按分类分页。
create index if not exists notifications_recipient_created_idx
  on public.notifications (recipient_id, created_at desc);

create index if not exists notifications_recipient_unread_idx
  on public.notifications (recipient_id)
  where read_at is null;

create index if not exists notifications_recipient_category_idx
  on public.notifications (recipient_id, notification_category, created_at desc);

-- =========================================================
-- 2. 互动通知统一触发器（点赞去重 / 取消撤回 / 评论点赞）
-- =========================================================
-- 替换原来只会「插入」的 create_entity_like_notification：
-- 那个版本每次点赞都插一条，取消再点就重复了。
drop trigger if exists trig_create_entity_like_notification on public.interactions;
drop function if exists public.create_entity_like_notification();

create or replace function public.handle_interaction_notification()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_actor uuid;
  v_owner uuid;
  v_post uuid;
begin
  if tg_op = 'INSERT' then
    if new.interaction_type in ('like', 'blog_good', 'product_good')
       and new.target_type = 'entity' then
      select e.user_id into v_owner from public.entities e where e.id = new.entity_id;
      if v_owner is not null and v_owner <> new.user_id then
        -- 同一个人对同一条内容的赞只保留一条：
        -- 取消再点、或历史数据里已经存在，都不再追加。
        if not exists (
          select 1 from public.notifications n
          where n.recipient_id = v_owner
            and n.actor_id = new.user_id
            and n.notification_type = 'like'
            and n.entity_id = new.entity_id
        ) then
          insert into public.notifications(
            recipient_id, actor_id, notification_type, title, body, entity_id
          ) values (
            v_owner, new.user_id, 'like', '收到一个赞', '有人点赞了你的动态。', new.entity_id
          );
        end if;
      end if;
    elsif new.interaction_type = 'comment_like' then
      -- 评论点赞：interactions.entity_id 存的是评论 id，
      -- notifications.entity_id 存帖子 id（点了才能跳到详情页），
      -- comment_id 存被赞的评论。
      select c.user_id, c.entity_id into v_owner, v_post
      from public.comments c where c.id = new.entity_id;
      if v_owner is not null and v_owner <> new.user_id then
        if not exists (
          select 1 from public.notifications n
          where n.recipient_id = v_owner
            and n.actor_id = new.user_id
            and n.notification_type = 'comment_like'
            and n.comment_id = new.entity_id
        ) then
          insert into public.notifications(
            recipient_id, actor_id, notification_type, title, body, entity_id, comment_id
          ) values (
            v_owner, new.user_id, 'comment_like', '收到一个赞',
            '有人点赞了你的评论。', v_post, new.entity_id
          );
        end if;
      end if;
    end if;
    return new;
  end if;

  -- DELETE：取消点赞时撤回还没读的那条通知。
  -- 已读的保留，作为历史记录；否则会出现「X 赞了你」点进去却没有赞。
  v_actor := old.user_id;
  if old.interaction_type in ('like', 'blog_good', 'product_good')
     and old.target_type = 'entity' then
    delete from public.notifications n
    where n.actor_id = v_actor
      and n.notification_type = 'like'
      and n.entity_id = old.entity_id
      and n.read_at is null;
  elsif old.interaction_type = 'comment_like' then
    delete from public.notifications n
    where n.actor_id = v_actor
      and n.notification_type = 'comment_like'
      and n.comment_id = old.entity_id
      and n.read_at is null;
  end if;
  return old;
end;
$$;

drop trigger if exists trig_interaction_notification on public.interactions;
create trigger trig_interaction_notification
  after insert or delete on public.interactions
  for each row execute function public.handle_interaction_notification();

-- =========================================================
-- 3. 已读接口
-- =========================================================
-- 按 id 批量置已读（聚合消息一次要把整组都标掉）。
create or replace function public.mark_notifications_read(p_ids uuid[])
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
begin
  update public.notifications
  set read_at = coalesce(read_at, now())
  where recipient_id = auth.uid()
    and id = any (p_ids)
    and read_at is null;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.mark_notifications_read(uuid[]) from public, anon;
grant execute on function public.mark_notifications_read(uuid[]) to authenticated;

-- 全部已读：加分类参数后要把旧的零参版本删掉，否则 PostgREST 会出现重载歧义。
drop function if exists public.mark_all_notifications_read();

create or replace function public.mark_all_notifications_read(p_category text default null)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
begin
  update public.notifications
  set read_at = coalesce(read_at, now())
  where recipient_id = auth.uid()
    and read_at is null
    and (p_category is null or p_category = '' or notification_category = p_category);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.mark_all_notifications_read(text) from public, anon;
grant execute on function public.mark_all_notifications_read(text) to authenticated;

-- 分类未读数：底部角标和 Tab 小红点共用一次调用，不重复扫表。
create or replace function public.notification_unread_summary()
returns jsonb
language sql
stable
security definer
set search_path = pg_catalog, public
as $$
  select jsonb_build_object(
    'all', count(*),
    'interaction', count(*) filter (where notification_category = 'interaction'),
    'official', count(*) filter (where notification_category = 'official'),
    'system', count(*) filter (where notification_category = 'system')
  )
  from public.notifications
  where recipient_id = auth.uid() and read_at is null;
$$;

revoke all on function public.notification_unread_summary() from public, anon;
grant execute on function public.notification_unread_summary() to authenticated;

-- =========================================================
-- 4. 聚合分页查询
-- =========================================================
-- 聚合只在展示层做，原始通知一条不少地留在 notifications 里。
-- 只有「点赞类」会合并：评论和回复带着具体内容，合并成一条就读不懂了。
create or replace function public.notification_page(
  p_category text default null,
  p_limit integer default 20,
  p_offset integer default 0
)
returns jsonb
language sql
stable
security invoker
set search_path = pg_catalog, public
as $$
with mine as (
  select n.*
  from public.notifications n
  where n.recipient_id = auth.uid()
    and (p_category is null or p_category = '' or n.notification_category = p_category)
),
keyed as (
  select
    m.*,
    case
      when m.notification_type in ('like', 'comment_like')
        then m.notification_type || ':' || coalesce(m.entity_id::text, '-')
             || ':' || coalesce(m.comment_id::text, '-')
      else m.id::text
    end as group_key
  from mine m
),
aggregated as (
  select
    k.group_key,
    array_agg(k.id order by k.created_at desc) as ids,
    (array_agg(k.notification_type order by k.created_at desc))[1] as ntype,
    (array_agg(k.entity_id order by k.created_at desc))[1] as entity_id,
    (array_agg(k.comment_id order by k.created_at desc))[1] as comment_id,
    (array_agg(k.request_id order by k.created_at desc))[1] as request_id,
    (array_agg(k.title order by k.created_at desc))[1] as title,
    (array_agg(k.body order by k.created_at desc))[1] as body,
    (array_agg(k.actor_id order by k.created_at desc))[1] as latest_actor,
    array_agg(distinct k.actor_id) filter (where k.actor_id is not null) as actor_ids,
    count(distinct k.actor_id) as actor_count,
    max(k.created_at) as created_at,
    bool_or(k.read_at is null) as unread
  from keyed k
  group by k.group_key
),
paged as (
  select *
  from aggregated
  order by created_at desc
  limit greatest(1, least(p_limit, 50))
  offset greatest(0, p_offset)
)
select coalesce(
  jsonb_agg(
    jsonb_build_object(
      'group_key', pg.group_key,
      'ids', to_jsonb(pg.ids),
      'type', pg.ntype,
      'entity_id', pg.entity_id,
      'comment_id', pg.comment_id,
      'request_id', pg.request_id,
      'title', pg.title,
      'body', pg.body,
      'created_at', pg.created_at,
      'unread', pg.unread,
      'actor_count', greatest(pg.actor_count, 0),
      'latest_actor_name', (
        select up.nickname from public.user_profiles up where up.id = pg.latest_actor
      ),
      'latest_actor_avatar', (
        select up.avatar_url from public.user_profiles up where up.id = pg.latest_actor
      ),
      'actors', coalesce((
        select jsonb_agg(
                 jsonb_build_object(
                   'id', up.id,
                   'nickname', up.nickname,
                   'avatar_url', up.avatar_url
                 )
                 order by array_position(pg.actor_ids, up.id)
               )
        from public.user_profiles up
        where up.id = any ((pg.actor_ids)[1:3])
      ), '[]'::jsonb),
      'entity_title', (
        select e.title from public.entities e where e.id = pg.entity_id
      ),
      'entity_cover', (
        select m.url from public.media m
        where m.entity_id = pg.entity_id and m.media_type = 'image'
        order by m.sort_order asc
        limit 1
      ),
      'comment_preview', (
        select c.content from public.comments c where c.id = pg.comment_id
      ),
      -- 目标是否还能打开：删了或被隐藏的内容不该让用户点进去看到白屏。
      'target_alive', case
        when pg.entity_id is null then false
        when pg.ntype = 'comment_like' then exists (
          select 1 from public.comments c
          join public.entities e on e.id = c.entity_id
          where c.id = pg.comment_id
            and coalesce(c.is_deleted, false) = false
            and c.moderation_status = 'visible'
            and e.moderation_status = 'visible'
        )
        else exists (
          select 1 from public.entities e
          where e.id = pg.entity_id and e.moderation_status = 'visible'
        )
      end
    )
    order by pg.created_at desc
  ),
  '[]'::jsonb
)
from paged pg;
$$;

grant execute on function public.notification_page(text, integer, integer) to authenticated;
