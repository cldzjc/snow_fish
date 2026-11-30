-- 含视频的内容转人工审核；同时让系统内部流转能改写管控字段
--
-- 产品规则：视频不做机器审核（纯异步 + 按帧计费 + 需 MTS 授权，成本与复杂度都不划算），
-- 改为只要帖子里有视频就转 pending，由管理员在管理中心逐个看。

-- 1. entities 允许 pending 状态
alter table public.entities drop constraint if exists entities_moderation_status_check;
alter table public.entities add constraint entities_moderation_status_check
  check (moderation_status = any (array['visible', 'pending', 'hidden', 'removed']));

-- 2. 作者不能自己改审核状态（管理员、service_role、系统内部除外）
create or replace function public.guard_moderation_status()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_bypass text := coalesce(current_setting('skneo.system_moderation', true), '');
begin
  if v_bypass = 'on' then
    return new;
  end if;
  if coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;

  if tg_op = 'INSERT' then
    return new;
  end if;

  if new.moderation_status is distinct from old.moderation_status
     and not public.is_admin() then
    raise exception '内容状态只能由管理员变更'
      using errcode = 'insufficient_privilege';
  end if;
  return new;
end;
$function$;

drop trigger if exists entities_guard_moderation on public.entities;
create trigger entities_guard_moderation
  before insert or update on public.entities
  for each row execute function public.guard_moderation_status();

-- 3. 让既有的 protect_user_content_fields 认识系统开关
create or replace function public.protect_user_content_fields()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
declare
  v_bypass text := coalesce(current_setting('skneo.system_moderation', true), '');
begin
  if public.is_admin() or v_bypass = 'on'
     or coalesce(auth.role(), '') = 'service_role' then
    return new;
  end if;

  if tg_table_name = 'entities' then
    new.user_id := old.user_id;
    new.entity_type := old.entity_type;
    new.moderation_status := old.moderation_status;
    new.moderation_reason := old.moderation_reason;
    new.moderated_by := old.moderated_by;
    new.moderated_at := old.moderated_at;
  elsif tg_table_name = 'comments' then
    new.user_id := old.user_id;
    new.entity_id := old.entity_id;
    new.parent_id := old.parent_id;
    new.like_count := old.like_count;
    new.is_deleted := old.is_deleted;
    new.deleted_at := old.deleted_at;
    new.author_nickname := old.author_nickname;
    new.author_avatar := old.author_avatar;
    new.moderation_status := old.moderation_status;
    new.moderation_reason := old.moderation_reason;
    new.moderated_by := old.moderated_by;
    new.moderated_at := old.moderated_at;
  end if;
  return new;
end;
$function$;

-- 4. 视频上传后把父内容转为待审
create or replace function public.mark_video_for_review()
returns trigger
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if new.media_type <> 'video' or new.entity_id is null then
    return new;
  end if;

  perform set_config('skneo.system_moderation', 'on', true);
  update public.entities
  set moderation_status = 'pending',
      moderation_reason = '含视频，等待人工审核',
      updated_at = now()
  where id = new.entity_id
    and moderation_status = 'visible';
  perform set_config('skneo.system_moderation', 'off', true);

  return new;
end;
$function$;

drop trigger if exists media_video_review on public.media;
create trigger media_video_review
  after insert on public.media
  for each row execute function public.mark_video_for_review();

-- 5. 管理端：待审列表
create or replace function public.admin_pending_entities(p_limit integer default 50)
returns table (
  id uuid,
  entity_type text,
  title text,
  content text,
  user_id uuid,
  nickname text,
  moderation_reason text,
  created_at timestamptz,
  has_video boolean,
  media_urls text[]
)
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
begin
  if not public.is_admin() then
    raise exception '仅管理员可查看' using errcode = 'insufficient_privilege';
  end if;

  return query
  select e.id, e.entity_type, e.title, e.content, e.user_id,
         p.nickname, e.moderation_reason, e.created_at,
         exists (
           select 1 from public.media m
           where m.entity_id = e.id and m.media_type = 'video'
         ) as has_video,
         coalesce(
           (select array_agg(m.url order by m.sort_order)
            from public.media m where m.entity_id = e.id),
           '{}'::text[]
         ) as media_urls
  from public.entities e
  left join public.user_profiles p on p.id = e.user_id
  where e.moderation_status = 'pending'
  order by e.created_at asc
  limit p_limit;
end;
$function$;

revoke all on function public.admin_pending_entities(integer) from public, anon;
grant execute on function public.admin_pending_entities(integer) to authenticated;

-- 6. 管理端：通过 / 拒绝
create or replace function public.admin_set_entity_status(
  p_entity_id uuid,
  p_status text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $function$
declare
  v_author uuid;
  v_title text;
begin
  if not public.is_admin() then
    raise exception '仅管理员可操作' using errcode = 'insufficient_privilege';
  end if;
  if p_status not in ('visible', 'hidden', 'pending') then
    raise exception '不支持的状态：%', p_status using errcode = 'invalid_parameter_value';
  end if;

  select e.user_id, e.title into v_author, v_title
  from public.entities e where e.id = p_entity_id;
  if v_author is null then
    raise exception '内容不存在' using errcode = 'no_data_found';
  end if;

  perform set_config('skneo.system_moderation', 'on', true);
  update public.entities
  set moderation_status = p_status,
      moderation_reason = p_note,
      moderated_by = auth.uid(),
      moderated_at = now(),
      updated_at = now()
  where id = p_entity_id;
  perform set_config('skneo.system_moderation', 'off', true);

  if p_status = 'visible' then
    insert into public.notifications (
      recipient_id, actor_id, notification_type, title, body, entity_id
    ) values (
      v_author, auth.uid(), 'content_moderated', '内容已通过审核',
      coalesce(nullif(trim(p_note), ''), '「' || coalesce(v_title, '你的内容') || '」已经可以展示了。'),
      p_entity_id
    );
  elsif p_status = 'hidden' then
    insert into public.notifications (
      recipient_id, actor_id, notification_type, title, body, entity_id
    ) values (
      v_author, auth.uid(), 'content_moderated', '内容未通过审核',
      coalesce(nullif(trim(p_note), ''), '「' || coalesce(v_title, '你的内容') || '」不符合社区规范，已隐藏。'),
      p_entity_id
    );
  end if;
end;
$function$;

revoke all on function public.admin_set_entity_status(uuid, text, text) from public, anon;
grant execute on function public.admin_set_entity_status(uuid, text, text) to authenticated;
