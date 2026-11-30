-- 回滚：移除发布排序字段
-- 注意：admin_set_entity_status 的旧版本请从 20261128_user_moderation.sql 恢复。

drop index if exists public.entities_published_at_idx;
alter table public.entities drop column if exists published_at;
