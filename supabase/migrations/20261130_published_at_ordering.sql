-- 帖子「发布时间」排序字段
--
-- 背景：视频等需要人工审核的帖子会先以 pending 状态入库，
-- 审核通过后才对他人可见。如果首页仍按 created_at 排序，
-- 一条早上 8 点发布、9 点才审核通过的视频会排在 8 点半发的帖子下面，
-- 相当于「审核通过后也回不到最上面」。
--
-- 方案：新增 published_at 默认取 now()；
-- 由 admin_set_entity_status 在通过审核时刷成「此刻」。

alter table public.entities
  add column if not exists published_at timestamptz;

update public.entities
set published_at = created_at
where published_at is null;

alter table public.entities
  alter column published_at set default now();

create index if not exists entities_published_at_idx
  on public.entities (published_at desc);

-- 审核通过即视为「此刻发布」，让帖子回到信息流顶部。
create or replace function public.admin_set_entity_status(
  p_entity_id uuid,
  p_status text,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path to 'pg_catalog', 'public'
as $$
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
      updated_at = now(),
      -- 从待审变成可见时，把发布时间刷成「现在」，让它回到最新列表顶部
      published_at = case when p_status = 'visible' then now() else published_at end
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
$$;
