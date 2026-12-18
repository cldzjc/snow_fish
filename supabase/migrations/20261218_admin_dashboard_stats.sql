-- 管理员数据看板：最近 N 天每天的新增 + 累计量。
--
-- 只有管理员能调用（SECURITY DEFINER 里再判断一次 public.is_admin()）；
-- 一次请求返回全部数字，避免客户端连发一堆 count 查询。
--
-- 几个口径上的决定：
--   * 「新注册」读 auth.users.created_at —— user_profiles 没有创建时间列。
--   * 日期按北京时间切天：数据库是 UTC，直接分组会把晚上 8 点后的数据算到第二天。
--   * 帖子 / 约伴都排除 pin_section 非空的（那是管理员置顶内容，不是用户 UGC）。
--   * 已删除的评论不计入。

create or replace function public.admin_dashboard_stats(p_days integer default 14)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare
  v_tz constant text := 'Asia/Shanghai';
  v_days integer := greatest(1, least(60, coalesce(p_days, 14)));
  v_today date := (now() at time zone v_tz)::date;
  v_from date := v_today - (v_days - 1);
  v_activity_types constant text[] := array[
    'activity_ski', 'activity_photo', 'activity_food', 'activity_gear',
    'activity_other'
  ];
  v_series jsonb;
  v_totals jsonb;
begin
  if not public.is_admin() then
    raise exception '仅管理员可以查看数据看板' using errcode = 'insufficient_privilege';
  end if;

  with days as (
    select generate_series(v_from, v_today, interval '1 day')::date as d
  ),
  new_users as (
    select (u.created_at at time zone v_tz)::date as d, count(*)::int as n
      from auth.users u
     where (u.created_at at time zone v_tz)::date between v_from and v_today
     group by 1
  ),
  new_posts as (
    select (e.created_at at time zone v_tz)::date as d, count(*)::int as n
      from public.entities e
     where e.entity_type = 'post'
       and e.pin_section is null
       and (e.created_at at time zone v_tz)::date between v_from and v_today
     group by 1
  ),
  new_activities as (
    select (e.created_at at time zone v_tz)::date as d, count(*)::int as n
      from public.entities e
     where e.entity_type = any (v_activity_types)
       and e.pin_section is null
       and (e.created_at at time zone v_tz)::date between v_from and v_today
     group by 1
  ),
  new_comments as (
    select (c.created_at at time zone v_tz)::date as d, count(*)::int as n
      from public.comments c
     where coalesce(c.is_deleted, false) = false
       and (c.created_at at time zone v_tz)::date between v_from and v_today
     group by 1
  ),
  new_interactions as (
    select (i.created_at at time zone v_tz)::date as d, count(*)::int as n
      from public.interactions i
     where (i.created_at at time zone v_tz)::date between v_from and v_today
     group by 1
  ),
  joined as (
    select
      d.d,
      coalesce(nu.n, 0) as users,
      coalesce(np.n, 0) as posts,
      coalesce(na.n, 0) as activities,
      coalesce(nc.n, 0) as comments,
      coalesce(ni.n, 0) as interactions
    from days d
    left join new_users nu on nu.d = d.d
    left join new_posts np on np.d = d.d
    left join new_activities na on na.d = d.d
    left join new_comments nc on nc.d = d.d
    left join new_interactions ni on ni.d = d.d
    order by d.d
  )
  select jsonb_agg(
           jsonb_build_object(
             'date', to_char(j.d, 'YYYY-MM-DD'),
             'users', j.users,
             'posts', j.posts,
             'activities', j.activities,
             'comments', j.comments,
             'interactions', j.interactions
           )
           order by j.d
         )
    into v_series
    from joined j;

  select jsonb_build_object(
           'users', (select count(*)::int from auth.users),
           'posts', (
             select count(*)::int from public.entities
              where entity_type = 'post' and pin_section is null
           ),
           'activities', (
             select count(*)::int from public.entities
              where entity_type = any (v_activity_types) and pin_section is null
           ),
           'comments', (
             select count(*)::int from public.comments
              where coalesce(is_deleted, false) = false
           ),
           'interactions', (select count(*)::int from public.interactions),
           'open_reports', (
             select count(*)::int from public.reports
              where status in ('open', 'reviewing')
           ),
           'pending_entities', (
             select count(*)::int from public.entities
              where moderation_status = 'pending'
           )
         )
    into v_totals;

  return jsonb_build_object(
    'generated_at', now(),
    'days', v_days,
    'today', coalesce(v_series -> -1, '{}'::jsonb),
    'totals', v_totals,
    'series', coalesce(v_series, '[]'::jsonb)
  );
end;
$$;

revoke all on function public.admin_dashboard_stats(integer) from public, anon;
grant execute on function public.admin_dashboard_stats(integer) to authenticated;
