-- 回滚 20261130_media_visibility.sql

drop policy if exists media_select_visible on public.media;

drop policy if exists media_select_public on public.media;
create policy media_select_public on public.media
  for select to anon, authenticated
  using (true);
