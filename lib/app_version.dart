/// 部署版本号（语义化版本）。
///
/// 每次发布到 Cloudflare 前手动递增：
///   1.0.1 → 1.0.2（修 bug）→ 1.1.0（加功能）→ 2.0.0（大改）
/// 只允许追加，不要回退已发布过的编号。
const String appVersion = '2.15.9';

/// 本次版本包含的主要变更，便于对照线上是否为预期版本。
const String appVersionNote = '修复注册时偶发 user_profiles_pkey 重复键报错：资料补齐并发合并 + upsert；注册/登录不再因资料补齐失败而误报失败';
