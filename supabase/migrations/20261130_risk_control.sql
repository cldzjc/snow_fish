-- 风控：发布频率限制 + 管理员紧急告警 + 活动成员手机号可见规则
--
-- 目标（对应产品要求）：
--   1. 单个账号不可能在一分钟内刷出上百条内容（硬限流，直接拒绝写入）。
--   2. 发布量异常时给所有管理员发一条即时告警，管理员可以选择封号或忽略。
--   3. 活动详情里：发起者能看到所有已同意参与者的手机号，参与者只能看到发起者的，
--      未加入的人什么都看不到；成员之间能看到彼此的头像和昵称。

-- ---------------------------------------------------------------------------
-- 1. notifications 增加 risk_alert 类型
-- ---------------------------------------------------------------------------
alter table public.notifications
  drop constraint if exists notifications_notification_type_check;

alter table public.notifications
  add constraint notifications_notification_type_check
  check (
    notification_type = any (array[
      'content_moderated',
      'account_restricted',
      'report_resolved',
      'comment',
      'reply',
      'like',
      'system',
      'activity_request',
      'activity_accepted',
      'activity_declined',
      'activity_cancelled',
      'risk_alert'
    ])
  );

-- ---------------------------------------------------------------------------
-- 2. 硬限流阈值集中到一处，方便调整
-- ---------------------------------------------------------------------------
--   帖子 / 活动：60 秒内最多 10 条（正常用户发不到，脚本一定超）
--   评论：      60 秒内最多 20 条
--   告警阈值：  帖子 60 秒内 4 条、评论 60 秒内 10 条 —— 到这个量就该人看一眼了
create or replace function public.risk_limits()
returns table (
  entity_block integer,
  entity_alert integer,
  comment_block integer,
  comment_alert integer,
  window_seconds integer
)
language sql
immutable
as $function$
  select 10, 4, 20, 10, 60;
$function$;

-- ---------------------------------------------------------------------------
-- 3. 给所有管理员发告警（同一用户 10 分钟内只发一次，避免刷屏）
-- ---------------------------------------------------------------------------
create or replace function public.raise_risk_alert(
  p_user_id uuid,
  p_kind text,
  p_count integer,
  p_window integer
)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_nickname text;
  v_recent integer;
  v_title text;
begin
  -- 10 分钟内已经报过同一个人，就不再重复打扰
  select count(*) into v_recent
  from public.notifications n
  where n.notification_type = 'risk_alert'
    and n.actor_id = p_user_id
    and n.created_at > now() - interval '10 minutes';
  if v_recent > 0 then
    return;
  end if;

  select coalesce(nullif(trim(p.nickname), ''), '雪友')
  into v_nickname
  from public.user_profiles p
  where p.id = p_user_id;

  v_title := '疑似刷屏：' || coalesce(v_nickname, '雪友')
    || ' 在 ' || p_window || ' 秒内发布了 ' || p_count || ' 条' || p_kind;

  insert into public.notifications (
    recipient_id, actor_id, notification_type, title, body
  )
  select a.id, p_user_id, 'risk_alert', v_title,
    '确认是恶意刷屏就封禁该账号，内容会一并隐藏；如果是正常使用，点「不必理会」即可。'
  from public.user_profiles a
  where a.role = 'admin';
end;
$function$;

-- ---------------------------------------------------------------------------
-- 4. 帖子 / 活动写入前的限流检查
-- ---------------------------------------------------------------------------
create or replace function public.enforce_entity_rate_limit()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_limits record;
  v_count integer;
begin
  select * into v_limits from public.risk_limits();

  select count(*) into v_count
  from public.entities e
  where e.user_id = new.user_id
    and e.created_at > now() - make_interval(secs => v_limits.window_seconds);

  if v_count >= v_limits.entity_block then
    raise exception '发布太频繁了，请稍后再试'
      using errcode = 'check_violation';
  end if;

  if v_count + 1 >= v_limits.entity_alert then
    perform public.raise_risk_alert(
      new.user_id, '内容', v_count + 1, v_limits.window_seconds
    );
  end if;

  return new;
end;
$function$;

drop trigger if exists entities_rate_limit on public.entities;
create trigger entities_rate_limit
  before insert on public.entities
  for each row execute function public.enforce_entity_rate_limit();

-- ---------------------------------------------------------------------------
-- 5. 评论限流
-- ---------------------------------------------------------------------------
create or replace function public.enforce_comment_rate_limit()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_limits record;
  v_count integer;
begin
  select * into v_limits from public.risk_limits();

  select count(*) into v_count
  from public.comments c
  where c.user_id = new.user_id
    and c.created_at > now() - make_interval(secs => v_limits.window_seconds);

  if v_count >= v_limits.comment_block then
    raise exception '评论太频繁了，请稍后再试'
      using errcode = 'check_violation';
  end if;

  if v_count + 1 >= v_limits.comment_alert then
    perform public.raise_risk_alert(
      new.user_id, '评论', v_count + 1, v_limits.window_seconds
    );
  end if;

  return new;
end;
$function$;

drop trigger if exists comments_rate_limit on public.comments;
create trigger comments_rate_limit
  before insert on public.comments
  for each row execute function public.enforce_comment_rate_limit();

-- ---------------------------------------------------------------------------
-- 6. 活动成员联系方式
-- ---------------------------------------------------------------------------
-- 规则：
--   发起者   -> 看到所有已同意参与者的手机号
--   参与者   -> 只看到发起者的手机号，其他人的号码为 null
--   未加入   -> 什么都看不到
-- 昵称 / 头像对所有成员可见，用于在活动页展示参与者。
create or replace function public.activity_member_contacts(p_entity_id uuid)
returns table (
  user_id uuid,
  nickname text,
  avatar_url text,
  phone text,
  is_organiser boolean
)
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_uid uuid := auth.uid();
  v_organiser uuid;
  v_member boolean;
begin
  if v_uid is null then
    raise exception '请先登录' using errcode = 'insufficient_privilege';
  end if;

  select e.user_id into v_organiser
  from public.entities e
  where e.id = p_entity_id;

  if v_organiser is null then
    return;
  end if;

  select exists (
    select 1 from public.activity_requests r
    where r.entity_id = p_entity_id
      and r.applicant_id = v_uid
      and r.status = 'accepted'
  ) into v_member;

  if v_uid <> v_organiser and not v_member then
    return;
  end if;

  return query
  select
    p.id,
    p.nickname,
    p.avatar_url,
    case
      when v_uid = v_organiser then c.phone
      when p.id = v_organiser then c.phone
      else null
    end,
    (p.id = v_organiser)
  from (
    select v_organiser as id
    union
    select r.applicant_id
    from public.activity_requests r
    where r.entity_id = p_entity_id
      and r.status = 'accepted'
  ) m
  join public.user_profiles p on p.id = m.id
  left join public.user_contacts c on c.user_id = m.id
  order by (p.id = v_organiser) desc, p.id;
end;
$function$;

revoke all on function public.activity_member_contacts(uuid) from public, anon;
grant execute on function public.activity_member_contacts(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- 7. 管理员「不必理会」
-- ---------------------------------------------------------------------------
-- 关掉这条告警并把该用户加入 10 分钟静默期，避免紧接着又弹一次。
create or replace function public.dismiss_risk_alert(p_notification_id uuid)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_is_admin boolean;
begin
  select exists (
    select 1 from public.user_profiles
    where id = auth.uid() and role = 'admin'
  ) into v_is_admin;
  if not v_is_admin then
    raise exception '仅管理员可操作' using errcode = 'insufficient_privilege';
  end if;

  update public.notifications
  set read_at = now()
  where id = p_notification_id
    and recipient_id = auth.uid()
    and notification_type = 'risk_alert';
end;
$function$;

revoke all on function public.dismiss_risk_alert(uuid) from public, anon;
grant execute on function public.dismiss_risk_alert(uuid) to authenticated;
