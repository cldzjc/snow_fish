-- 回滚 20261130_risk_control.sql

drop trigger if exists comments_rate_limit on public.comments;
drop function if exists public.enforce_comment_rate_limit();

drop trigger if exists entities_rate_limit on public.entities;
drop function if exists public.enforce_entity_rate_limit();

drop function if exists public.dismiss_risk_alert(uuid);
drop function if exists public.activity_member_contacts(uuid);
drop function if exists public.raise_risk_alert(uuid, text, integer, integer);
drop function if exists public.risk_limits();

-- 恢复通知类型约束（risk_alert 行会被一并清理）
delete from public.notifications where notification_type = 'risk_alert';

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
      'activity_cancelled'
    ])
  );
