-- 回滚 20261130_video_manual_review.sql

drop trigger if exists media_video_review on public.media;
drop function if exists public.mark_video_for_review();

drop function if exists public.admin_set_entity_status(uuid, text, text);
drop function if exists public.admin_pending_entities(integer);

drop trigger if exists entities_guard_moderation on public.entities;
drop function if exists public.guard_moderation_status();

-- 恢复 protect_user_content_fields 的原始实现（不含系统开关）
create or replace function public.protect_user_content_fields()
returns trigger
language plpgsql
set search_path to 'public'
as $function$
begin
  if not public.is_admin() then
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
  end if;
  return new;
end;
$function$;

-- 先把 pending 的内容放回 visible，再收紧约束
update public.entities set moderation_status = 'visible'
where moderation_status = 'pending';

alter table public.entities drop constraint if exists entities_moderation_status_check;
alter table public.entities add constraint entities_moderation_status_check
  check (moderation_status = any (array['visible', 'hidden', 'removed']));
