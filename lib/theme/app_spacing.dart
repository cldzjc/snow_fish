/// 间距、圆角、尺寸常量。
class AppSpace {
  const AppSpace._();

  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 40;
}

class AppRadius {
  const AppRadius._();

  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double sheet = 28;
}

class AppSize {
  const AppSize._();

  /// 最小可点击高度。
  static const double tap = 44;

  /// 顶部栏高度。
  static const double appBar = 56;

  /// 内容区最大宽度（平板/桌面居中）。
  static const double pageMax = 600;

  /// 列表头像。
  static const double avatar = 44;

  /// 评论头像。
  static const double avatarSmall = 32;

  /// 个人主页封面展示高度。
  static const double profileCover = 238;

  /// 个人主页封面的裁剪比例，和上面展示高度的手机端比例对齐，
  /// 这样裁完的图在主页上基本不需要二次裁切。
  static const double profileCoverAspect = 3 / 2;
}
