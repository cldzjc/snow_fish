import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// 表单字段容器：字段名在上，控件在下。
class AppField extends StatelessWidget {
  const AppField({
    super.key,
    required this.label,
    required this.child,
    this.requiredMark = false,
    this.note,
  });

  final String label;
  final Widget child;
  final bool requiredMark;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: AppText.label.copyWith(color: colors.muted)),
            if (requiredMark)
              Text(' *', style: AppText.label.copyWith(color: colors.danger)),
            if (note != null) ...[
              const SizedBox(width: AppSpace.sm),
              Text(note!, style: AppText.caption.copyWith(color: colors.muted)),
            ],
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        child,
      ],
    );
  }
}

/// iOS 风格输入框：浮动标签 + 校验反馈。
///
/// 三个体验点：
/// 1. **浮动标签**：没输入时标签在框内当占位符，聚焦或有内容后缩小浮到框上方，
///    始终看得到字段名，不会出现「输完就忘了这是什么框」。
/// 2. **校验反馈**：出错时整个框水平轻晃一下、边框变红、提示从下方滑入；
///    错误消失后提示自动收起。
/// 3. **不加装饰**：无阴影、无填充，只有一条细边框。
class AppTextField extends StatefulWidget {
  const AppTextField({
    super.key,
    this.controller,
    this.label,
    this.hint,
    this.minLines = 1,
    this.maxLines = 1,
    this.keyboardType,
    this.obscureText = false,
    this.enabled = true,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.maxLength,
    this.style,
    this.borderless = false,
    this.errorText,
    this.prefixIcon,
    this.textInputAction,
  });

  final TextEditingController? controller;

  /// 浮动标签；为空时退化成普通占位符输入框。
  final String? label;

  /// 占位符；有 [label] 时只在聚焦后作为副提示出现。
  final String? hint;

  final int minLines;
  final int maxLines;
  final TextInputType? keyboardType;
  final bool obscureText;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final int? maxLength;

  /// 自定义正文样式（发布页的标题输入会用到更大的字号）。
  final TextStyle? style;

  /// 无外框输入，用于信息流式的发布页。
  final bool borderless;

  /// 出错提示；从空变为非空时触发晃动。
  final String? errorText;

  final Widget? prefixIcon;
  final TextInputAction? textInputAction;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void didUpdateWidget(covariant AppTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hadError = (oldWidget.errorText ?? '').isNotEmpty;
    final hasError = (widget.errorText ?? '').isNotEmpty;
    if (hasError && !hadError) _shake.forward(from: 0);
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final textStyle = widget.style ?? AppText.body.copyWith(color: colors.ink);
    final hasError = (widget.errorText ?? '').isNotEmpty;
    final borderColor = hasError ? colors.danger : colors.line;
    final labelStyle = AppText.caption.copyWith(
      color: hasError ? colors.danger : colors.muted,
    );

    final border = widget.borderless
        ? InputBorder.none
        : OutlineInputBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            borderSide: BorderSide(color: borderColor),
          );

    final field = TextField(
      controller: widget.controller,
      minLines: widget.minLines,
      maxLines: widget.obscureText ? 1 : widget.maxLines,
      keyboardType: widget.keyboardType,
      obscureText: widget.obscureText,
      enabled: widget.enabled,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      autofocus: widget.autofocus,
      maxLength: widget.maxLength,
      textInputAction: widget.textInputAction,
      cursorColor: colors.ink,
      style: textStyle,
      decoration: InputDecoration(
        // labelText + auto 就是原生浮动标签：空且未聚焦时缩在框内，
        // 聚焦或有内容后浮到框上方。
        labelText: widget.label,
        labelStyle: labelStyle,
        floatingLabelStyle: labelStyle,
        hintText: widget.hint,
        hintStyle: textStyle.copyWith(color: colors.muted),
        prefixIcon: widget.prefixIcon,
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        border: border,
        enabledBorder: border,
        focusedBorder: border,
        disabledBorder: border,
        errorBorder: border,
        focusedErrorBorder: border,
        // 错误提示自己在下方画，关掉 Material 自带的那套。
        errorStyle: const TextStyle(height: 0, fontSize: 0),
        errorText: hasError ? '' : null,
        filled: false,
        isDense: true,
        contentPadding: widget.borderless
            ? const EdgeInsets.symmetric(vertical: AppSpace.sm)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        counterStyle: AppText.caption.copyWith(color: colors.muted),
      ),
    );

    if (widget.borderless) return field;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedBuilder(
          animation: _shake,
          builder: (context, child) => Transform.translate(
            // 左右 4px、衰减 4 次的抖动，比匀速晃更像「被撞了一下」。
            offset: Offset(_shakeDx(_shake.value), 0),
            child: child,
          ),
          child: field,
        ),
        _ErrorHint(text: widget.errorText),
      ],
    );
  }

  /// 0 → 0：四段快速左右摆，幅度线性衰减。
  static double _shakeDx(double t) => _shakeOffset(t);
}

/// 0 → 0：四段快速左右摆，幅度线性衰减。
double _shakeOffset(double t) {
  if (t <= 0 || t >= 1) return 0;
  final cycles = 4 * t;
  final index = cycles.floor();
  final phase = cycles - index;
  final direction = index.isEven ? 1.0 : -1.0;
  return 4 * (1 - t) * direction * (1 - phase);
}

/// 从下方滑入、错误消失后自动收起的提示行。
class _ErrorHint extends StatelessWidget {
  const _ErrorHint({required this.text});

  final String? text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final message = (text ?? '').trim();
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: message.isEmpty
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 6, left: 2),
              child: Text(
                message,
                style: AppText.caption.copyWith(color: colors.danger),
              ),
            ),
    );
  }
}

/// 点选型字段：外观和 [AppTextField] 完全一致（浮动标签 + 细边框），
/// 只是内容由面板选择而不是键盘输入。
class AppPickerField extends StatefulWidget {
  const AppPickerField({
    super.key,
    required this.label,
    required this.value,
    required this.hint,
    required this.onTap,
    this.errorText,
    this.enabled = true,
  });

  final String label;
  final String value;
  final String hint;
  final VoidCallback onTap;
  final String? errorText;
  final bool enabled;

  @override
  State<AppPickerField> createState() => _AppPickerFieldState();
}

class _AppPickerFieldState extends State<AppPickerField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void didUpdateWidget(covariant AppPickerField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final hadError = (oldWidget.errorText ?? '').isNotEmpty;
    final hasError = (widget.errorText ?? '').isNotEmpty;
    if (hasError && !hadError) _shake.forward(from: 0);
  }

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hasError = (widget.errorText ?? '').isNotEmpty;
    final borderColor = hasError ? colors.danger : colors.line;
    final labelStyle = AppText.caption.copyWith(
      color: hasError ? colors.danger : colors.muted,
    );
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppRadius.md),
      borderSide: BorderSide(color: borderColor),
    );
    final empty = widget.value.trim().isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedBuilder(
          animation: _shake,
          builder: (context, child) => Transform.translate(
            offset: Offset(_shakeOffset(_shake.value), 0),
            child: child,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: widget.enabled ? widget.onTap : null,
            child: InputDecorator(
              // 不能用 isEmpty: true：那会让 label 缩在框内当占位符，和下面
              // 我们自己画的提示文字（"选择雪场"）叠在一起变成重影。
              // 让 label 永远浮在边框上方，框内只放提示 / 选中的值。
              isEmpty: false,
              decoration: InputDecoration(
                labelText: widget.label,
                floatingLabelBehavior: FloatingLabelBehavior.always,
                labelStyle: labelStyle,
                floatingLabelStyle: labelStyle,
                border: border,
                enabledBorder: border,
                focusedBorder: border,
                disabledBorder: border,
                errorBorder: border,
                focusedErrorBorder: border,
                errorStyle: const TextStyle(height: 0, fontSize: 0),
                errorText: hasError ? '' : null,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                suffixIcon: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 20,
                  color: widget.enabled ? colors.muted : colors.line,
                ),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 36,
                  minHeight: 36,
                ),
              ),
              child: Text(
                empty ? widget.hint : widget.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body.copyWith(
                  color: empty ? colors.muted : colors.ink,
                ),
              ),
            ),
          ),
        ),
        _ErrorHint(text: widget.errorText),
      ],
    );
  }
}

/// 下拉选项。
class AppOption<T> {  const AppOption(this.value, this.label);

  final T value;
  final String label;
}

/// 统一样式的下拉框。
///
/// 用 [DropdownButton] 而不是 [DropdownButtonFormField]，
/// 避免表单字段在值变化时被内部 state 冻结。
class AppDropdown<T> extends StatelessWidget {
  const AppDropdown({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.hint,
    this.enabled = true,
  });

  final List<AppOption<T>> options;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final String? hint;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hasValue = options.any((option) => option.value == value);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border.all(color: colors.line),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: hasValue ? value : null,
          isExpanded: true,
          isDense: true,
          hint: Text(
            hint ?? '',
            style: AppText.body.copyWith(color: colors.muted),
          ),
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 20,
            color: colors.muted,
          ),
          dropdownColor: colors.paper,
          borderRadius: BorderRadius.circular(AppRadius.md),
          style: AppText.body.copyWith(color: colors.ink),
          items: options
              .map(
                (option) => DropdownMenuItem<T>(
                  value: option.value,
                  child: Text(
                    option.label,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body.copyWith(color: colors.ink),
                  ),
                ),
              )
              .toList(),
          onChanged: enabled ? onChanged : null,
        ),
      ),
    );
  }
}
