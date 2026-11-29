-- media 的可读性跟随所属内容的可见性
--
-- 原策略是 media_select_public = true：任何访客都能列出全站 media 行，
-- 拿到 OSS 直链。只要内容审核采用「先审后发」，这条策略就等于把审核中的
-- 图片直接公开（含违规图）。改为跟随父内容。

drop policy if exists media_select_public on public.media;

drop policy if exists media_select_visible on public.media;
create policy media_select_visible on public.media
  for select to anon, authenticated
  using (
    entity_id is null
    or exists (
      select 1
      from public.entities e
      where e.id = media.entity_id
        and (
          e.moderation_status = 'visible'
          or e.user_id = (select auth.uid())
          or public.is_admin()
        )
    )
  );
