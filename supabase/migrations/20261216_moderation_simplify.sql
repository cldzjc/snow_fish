-- 审核状态简化 + 编辑后重新送审
--
-- 产品的决定：
--   * 机审能过 → visible；过不了 / 接口不可用 → pending 转人工；视频永远 pending。
--   * 人工不通过 → 直接删除内容，不再用 hidden 这一层（少一个状态，也少一套回溯逻辑）。
--   * 编辑已发布的内容必须先变回 pending，避免改坏的文案在复核前继续公开。
--
-- 不新增状态值：visible / pending 两个就够，hidden 只是历史数据里可能还留着。

-- =========================================================
-- 1. 编辑后重新送审：所有者把帖子置为 pending
-- =========================================================
-- 客户端不能直接改 moderation_status（protect_user_content_fields 会还原），
-- 所以走 SECURITY DEFINER + 系统开关。
create or replace function public.mark_entity_pending(p_entity_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_count integer;
begin
  if auth.uid() is null then
    raise exception '请先登录' using errcode = 'insufficient_privilege';
  end if;

  perform set_config('skneo.system_moderation', 'on', true);
  update public.entities
     set moderation_status = 'pending',
         moderation_reason = '等待审核'
   where id = p_entity_id
     and user_id = auth.uid()
     and moderation_status <> 'pending';
  get diagnostics v_count = row_count;
  perform set_config('skneo.system_moderation', 'off', true);

  return v_count > 0;
end;
$$;

revoke all on function public.mark_entity_pending(uuid) from public, anon;
grant execute on function public.mark_entity_pending(uuid) to authenticated;

-- =========================================================
-- 2. 人工审核不通过：直接删除 + 通知作者
-- =========================================================
-- OSS 对象由客户端先调 delete-oss-object（它才有 OSS 签名），
-- 这里只管数据库里的收尾。媒体/评论/报名都有 ON DELETE CASCADE，
-- interactions 没有外键所以要手动删。
create or replace function public.admin_reject_entity(
  p_entity_id uuid,
  p_note text default null
) returns void
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_author uuid;
  v_title text;
  v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  if not public.is_admin() then
    raise exception '仅管理员可操作' using errcode = 'insufficient_privilege';
  end if;

  select e.user_id, e.title
    into v_author, v_title
    from public.entities e
   where e.id = p_entity_id;
  if v_author is null then
    raise exception '内容不存在' using errcode = 'no_data_found';
  end if;

  insert into public.moderation_actions (
    moderator_id, action_type, target_type, target_id, reason
  ) values (
    auth.uid(), 'remove_content', 'entity', p_entity_id, v_note
  );

  if v_author <> auth.uid() then
    insert into public.notifications (
      recipient_id, actor_id, notification_type, title, body
    ) values (
      v_author, auth.uid(), 'content_moderated', '内容未通过审核',
      coalesce(
        v_note,
        '「' || coalesce(nullif(btrim(v_title), ''), '你的内容') || '」不符合社区规范，已删除。'
      )
    );
  end if;

  delete from public.interactions
   where (target_type = 'entity' and entity_id = p_entity_id)
      or (
        target_type = 'comment'
        and entity_id in (
          select c.id from public.comments c where c.entity_id = p_entity_id
        )
      );

  delete from public.comments where entity_id = p_entity_id;
  delete from public.media where entity_id = p_entity_id;
  delete from public.entities where id = p_entity_id;
end;
$$;

revoke all on function public.admin_reject_entity(uuid, text) from public, anon;
grant execute on function public.admin_reject_entity(uuid, text) to authenticated;
