import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// 等分 Tab，视觉参考 X：选中加粗黑字 + 下方一小段圆角指示条，未选中浅灰。
///
/// 原来字号 14、下划线由 Spacer 顶着，文字容易偏上、指示条离底线也远；
/// 现在用 Stack 把文字真正垂直居中，指示条贴底，切换时宽度收放。
class AppTabs extends StatelessWidget {
  const AppTabs({
    super.key,
    required this.tabs,
    required this.index,
    required this.onChanged,
    this.height = 44,
  });

  final List<String> tabs;
  final int index;
  final ValueChanged<int> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      height: height,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.line)),
      ),
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++)
            Expanded(
              child: Semantics(
                selected: i == index,
                button: true,
                child: InkWell(
                  onTap: () => onChanged(i),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // 文字略微上移，给底部的指示条留出呼吸空间，
                      // 否则 15px 的字压在线上会显得很挤。
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            tabs[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.label.copyWith(
                              fontSize: 15,
                              fontWeight: i == index
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: i == index ? colors.ink : colors.muted,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        bottom: 1,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          height: 3,
                          width: i == index ? 26 : 0,
                          decoration: BoxDecoration(
                            color: colors.ink,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 分段式筛选（用于约约约的地区与类型）。
class AppSegmented<T> extends StatelessWidget {
  const AppSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<AppOptionLike<T>> options;
  final T? value;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        for (final option in options)
          _Segment(
            label: option.label,
            selected: option.value == value,
            onTap: () => onChanged(option.value),
            colors: colors,
          ),
      ],
    );
  }
}

class AppOptionLike<T> {
  const AppOptionLike(this.value, this.label);

  final T value;
  final String label;
}

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.colors,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.ink : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: selected ? colors.ink : colors.line),
            ),
            child: Text(
              label,
              style: AppText.bodySmall.copyWith(
                color: selected ? colors.paper : colors.muted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
