import 'video_element_tap_stub.dart'
    if (dart.library.js_interop) 'video_element_tap_web.dart'
    as impl;

/// 注册「用户点了 HTML `<video>` 元素」的回调。
///
/// Flutter Web 的 `<video>` 平台视图会盖在画布上方吃掉点击，Flutter 的
/// GestureDetector 收不到；由 index.html 的脚本在捕获阶段拦截原生点击，
/// 交给这里注册的 Dart 回调处理。返回 true 表示已处理（JS 会阻止默认行为）。
void registerVideoElementTapHandler(bool Function(String url) handler) =>
    impl.registerVideoElementTapHandler(handler);
