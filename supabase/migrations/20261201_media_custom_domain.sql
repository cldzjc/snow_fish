-- 媒体地址切到自定义域名 media.skneo.club
--
-- 为什么换：OSS 默认域名（含传输加速域名）对 HEAD / Range 请求不返回 CORS 头，
-- 并对 2022-10-09 之后新建的 Bucket 强制加 Content-Disposition: attachment
-- （安全策略 0048-00000113），导致任何需要 JS 读取媒体字节的功能都会失败。
--
-- 执行时机：DNS 里 media.skneo.club 的 CNAME 已生效、OSS 也已绑定并开好 HTTPS
-- 之后再跑，否则头像和帖子图片会变成死链。
--
-- 回滚：把 replace() 的两个参数对调即可。

create or replace function public._swap_media_host(value text)
returns text
language sql
immutable
as $$
  select replace(
    replace(
      replace(
        value,
        'https://snow-fish-media.oss-cn-hongkong.aliyuncs.com/',
        'https://media.skneo.club/'
      ),
      'https://snow-fish-media.oss-accelerate.aliyuncs.com/',
      'https://media.skneo.club/'
    ),
    'http://snow-fish-media.oss-cn-hongkong.aliyuncs.com/',
    'https://media.skneo.club/'
  );
$$;

update public.media
set url = public._swap_media_host(url)
where url like '%aliyuncs.com/%';

update public.media
set thumbnail_url = public._swap_media_host(thumbnail_url)
where thumbnail_url like '%aliyuncs.com/%';

update public.user_profiles
set avatar_url = public._swap_media_host(avatar_url)
where avatar_url like '%aliyuncs.com/%';

update public.user_profiles
set background_url = public._swap_media_host(background_url)
where background_url like '%aliyuncs.com/%';

-- 活动封面等零散字段存在 entities.extra_data 里
update public.entities
set extra_data = regexp_replace(
  extra_data::text,
  'https?://snow-fish-media\.oss-(?:cn-hongkong|accelerate)\.aliyuncs\.com/',
  'https://media.skneo.club/',
  'g'
)::jsonb
where extra_data::text like '%aliyuncs.com/%';

drop function public._swap_media_host(text);
