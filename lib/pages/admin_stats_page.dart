import 'package:flutter/material.dart';

import '../services/admin_stats_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import '../utils/error_text.dart';
import '../widgets/app/app_icons.dart';
import '../widgets/app/app_state_views.dart';
import '../widgets/app/app_tabs.dart';

/// 管理员数据看板：每天新注册、发帖、评论、互动、约伴。
///
/// 只做「最近 14 天 + 今日 + 累计」，够回答「最近有没有人用」，
/// 不做复杂的留存/漏斗分析。
class AdminStatsPage extends StatefulWidget {
  const AdminStatsPage({super.key, this.loader});

  /// 测试时可注入假的取数逻辑；线上走 [AdminStatsService.fetch]。
  final Future<AdminStats> Function()? loader;

  @override
  State<AdminStatsPage> createState() => _AdminStatsPageState();
}

class _AdminStatsPageState extends State<AdminStatsPage> {
  static const int _days = 14;

  AdminStats? _stats;
  bool _loading = true;
  AdminStatMetric _metric = AdminStatMetric.posts;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool showSkeleton = true}) async {
    if (showSkeleton) {
      setState(() => _loading = true);
    }
    try {
      final stats = await (widget.loader ??
          () => AdminStatsService.fetch(days: _days))();
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (_stats != null) {
        // 已有数据时刷新失败：保留旧数据，只提示一下。
        setState(() => _loading = false);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(friendlyError(e, fallback: '刷新失败'))),
          );
        return;
      }
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('数据看板'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(AppIcons.refresh),
            onPressed: _loading ? null : () => _load(showSkeleton: false),
          ),
        ],
      ),
      body: _buildBody(colors),
    );
  }

  Widget _buildBody(AppColors colors) {
    final stats = _stats;
    if (stats == null) {
      if (_loading) return const AppLoadingSkeleton(rows: 3);
      return AppStateView.error(onRetry: _load);
    }
    return RefreshIndicator(
      onRefresh: () => _load(showSkeleton: false),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppSpace.xl,
          AppSpace.md,
          AppSpace.xl,
          AppSpace.huge,
        ),
        children: [
          _buildToday(stats, colors),
          const SizedBox(height: AppSpace.xxl),
          _buildSeries(stats, colors),
          const SizedBox(height: AppSpace.xxl),
          _buildTotals(stats, colors),
          const SizedBox(height: AppSpace.md),
          Text(
            '按北京时间切天 · 更新于 ${_prettyTime(stats.generatedAt)}',
            style: AppText.caption.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildToday(AdminStats stats, AppColors colors) {
    final today = stats.today;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('今天', style: AppText.title.copyWith(color: colors.ink)),
        const SizedBox(height: AppSpace.xs),
        Text(
          '${today.date.month} 月 ${today.date.day} 日',
          style: AppText.caption.copyWith(color: colors.muted),
        ),
        const SizedBox(height: AppSpace.md),
        Row(
          children: [
            Expanded(
              child: _MetricTile(
                label: '新注册',
                value: today.users,
                colors: colors,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: _MetricTile(
                label: '新帖子',
                value: today.posts,
                colors: colors,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        Row(
          children: [
            Expanded(
              child: _MetricTile(
                label: '评论',
                value: today.comments,
                colors: colors,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: _MetricTile(
                label: '互动',
                value: today.interactions,
                colors: colors,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          '今天新发起约伴 ${today.activities} 条',
          style: AppText.caption.copyWith(color: colors.muted),
        ),
      ],
    );
  }

  Widget _buildSeries(AdminStats stats, AppColors colors) {
    final series = stats.series;
    final values = series
        .map((day) => day.valueOf(_metric))
        .toList(growable: false);
    final total = stats.sumOf(_metric);
    final maxValue = values.isEmpty
        ? 0
        : values.reduce((a, b) => a > b ? a : b);
    final range = series.isEmpty
        ? ''
        : '${series.first.date.month}/${series.first.date.day} – '
              '${series.last.date.month}/${series.last.date.day}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '近 ${series.length} 天',
                style: AppText.title.copyWith(color: colors.ink),
              ),
            ),
            Text(
              '合计 $total',
              style: AppText.caption.copyWith(color: colors.muted),
            ),
          ],
        ),
        if (range.isNotEmpty) ...[
          const SizedBox(height: AppSpace.xs),
          Text(range, style: AppText.caption.copyWith(color: colors.muted)),
        ],
        const SizedBox(height: AppSpace.md),
        AppTabs(
          tabs: const ['注册', '帖子', '评论', '互动', '约伴'],
          index: _metric.index,
          onChanged: (index) =>
              setState(() => _metric = AdminStatMetric.values[index]),
        ),
        const SizedBox(height: AppSpace.lg),
        if (values.isEmpty || maxValue == 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xxl),
            child: Center(
              child: Text(
                '这段时间还没有新增',
                style: AppText.bodySmall.copyWith(color: colors.muted),
              ),
            ),
          )
        else
          SizedBox(
            height: 168,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < series.length; i++)
                  Expanded(
                    child: _DayBar(
                      date: series[i].date,
                      value: values[i],
                      maxValue: maxValue,
                      colors: colors,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTotals(AdminStats stats, AppColors colors) {
    final totals = stats.totals;
    final rows = <(String, int)>[
      ('总用户', totals.users),
      ('总帖子', totals.posts),
      ('总约伴', totals.activities),
      ('总评论', totals.comments),
      ('总互动', totals.interactions),
      ('待审内容', totals.pendingEntities),
      ('待处理举报', totals.openReports),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('累计', style: AppText.title.copyWith(color: colors.ink)),
        const SizedBox(height: AppSpace.md),
        Container(
          decoration: BoxDecoration(
            color: colors.soft,
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.lg,
                    vertical: AppSpace.md,
                  ),
                  decoration: BoxDecoration(
                    border: i == rows.length - 1
                        ? null
                        : Border(bottom: BorderSide(color: colors.line)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          rows[i].$1,
                          style: AppText.body.copyWith(color: colors.ink),
                        ),
                      ),
                      Text(
                        '${rows[i].$2}',
                        style: AppText.body.copyWith(
                          color: colors.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _prettyTime(DateTime value) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${value.month}-${two(value.day)} '
        '${two(value.hour)}:${two(value.minute)}';
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.colors,
  });

  final String label;
  final int value;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.lg,
        vertical: AppSpace.md,
      ),
      decoration: BoxDecoration(
        color: colors.soft,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: AppText.display.copyWith(color: colors.ink, fontSize: 28),
          ),
          const SizedBox(height: AppSpace.xxs),
          Text(label, style: AppText.caption.copyWith(color: colors.muted)),
        ],
      ),
    );
  }
}

class _DayBar extends StatelessWidget {
  const _DayBar({
    required this.date,
    required this.value,
    required this.maxValue,
    required this.colors,
  });

  final DateTime date;
  final int value;
  final int maxValue;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final ratio = maxValue <= 0 ? 0.0 : value / maxValue;
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        SizedBox(
          height: 14,
          child: Text(
            value == 0 ? '' : '$value',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, height: 1.2, color: colors.muted),
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: value == 0
              ? const SizedBox.shrink()
              : Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: (0.12 + ratio * 0.88).clamp(0.0, 1.0),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: colors.ink,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          height: 14,
          child: Text(
            '${date.day}',
            textAlign: TextAlign.center,
            maxLines: 1,
            style: TextStyle(fontSize: 10, height: 1.2, color: colors.muted),
          ),
        ),
      ],
    );
  }
}
