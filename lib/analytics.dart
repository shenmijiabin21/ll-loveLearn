import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Ink;

import 'domain.dart';
import 'main.dart';
import 'pinyin.dart';
import 'practice.dart' show InkBoard;
import 'remote.dart';

// 统计页配色：正确=绿、错字=红、待确认=琥珀、空白=灰
const _toneOk = verdictOk;
const _toneBad = verdictWarn;
const _tonePending = Color(0xFFB26A00);
const _toneBlank = Color(0xFFB6C2B1);

Color toneColor(Verdict? verdict) => switch (verdict) {
  Verdict.correct => _toneOk,
  Verdict.wrong => _toneBad,
  Verdict.pending => _tonePending,
  _ => _toneBlank,
};

/// 家长端学习情况面板：图形 + 文字，可下钻到词语/单字/每次笔迹。
class ChildAnalyticsPane extends ConsumerStatefulWidget {
  const ChildAnalyticsPane({super.key, required this.childId});

  final String childId;

  @override
  ConsumerState<ChildAnalyticsPane> createState() => _ChildAnalyticsPaneState();
}

class _ChildAnalyticsPaneState extends ConsumerState<ChildAnalyticsPane> {
  Future<ChildAnalytics>? _future;
  bool _byChar = false;
  final _search = TextEditingController();
  String _query = '';
  int _visible = 30;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _load() {
    _future = ref.read(apiClientProvider).childAnalytics(widget.childId);
  }

  void _reload() => setState(_load);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<ChildAnalytics>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Panel(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('统计加载失败'),
                  const SizedBox(height: 6),
                  Text(
                    '${snapshot.error}',
                    style: const TextStyle(color: textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  FilledButton(onPressed: _reload, child: const Text('重试')),
                ],
              ),
            ),
          );
        }
        final data = snapshot.data!;
        if (data.totals.isEmpty && data.last == null) {
          return const Panel(
            child: ListTile(
              leading: Icon(Icons.insights_outlined),
              title: Text('还没有练习记录'),
              subtitle: Text('孩子完成第一组听写后，这里会显示图形化统计。'),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SummaryRow(data: data),
            const SizedBox(height: 14),
            _TrendCard(practices: data.practices),
            const SizedBox(height: 16),
            _DetailSection(
              data: data,
              byChar: _byChar,
              query: _query,
              visible: _visible,
              search: _search,
              onMode: (byChar) => setState(() => _byChar = byChar),
              onQuery: (value) => setState(() {
                _query = value.trim();
                _visible = 30;
              }),
              onMore: () => setState(() => _visible += 60),
            ),
          ],
        );
      },
    );
  }
}

/// 本次练习 + 累计：环形正确率 + 判定分布条 + 数字
class _SummaryRow extends StatelessWidget {
  const _SummaryRow({required this.data});

  final ChildAnalytics data;

  @override
  Widget build(BuildContext context) {
    final last = data.last;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 620;
        final cards = [
          _SummaryCard(
            title: '本次练习',
            caption: last == null
                ? '还没有练习'
                : '${last.date} · ${last.kind}',
            tally: last,
            hint: last == null
                ? null
                : '本组 ${last.total} 题：正确 ${last.correct} · 错字 ${last.wrong}'
                      ' · 空白 ${last.blank} · 待确认 ${last.pending}',
          ),
          _SummaryCard(
            title: '累计',
            caption: '${data.practiceDays} 天 · ${data.totals.total} 题',
            tally: data.totals,
            hint: '正确 ${data.totals.correct} · 错字 ${data.totals.wrong}'
                ' · 空白 ${data.totals.blank} · 待确认 ${data.totals.pending}',
          ),
        ];
        if (!wide) {
          return Column(
            children: [
              cards.first,
              const SizedBox(height: 12),
              cards.last,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: cards.first),
            const SizedBox(width: 12),
            Expanded(child: cards.last),
          ],
        );
      },
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.title,
    required this.caption,
    required this.tally,
    this.hint,
  });

  final String title;
  final String caption;
  final VerdictTally? tally;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final data = tally;
    final percent = data?.accuracy;
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            Text(
              caption,
              style: const TextStyle(color: textMuted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _Donut(
                  percent: percent,
                  label: percent == null ? '—' : '$percent%',
                  caption: '正确率',
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _CountLine(
                        color: _toneOk,
                        label: '正确',
                        value: data?.correct ?? 0,
                        total: data?.total ?? 0,
                      ),
                      const SizedBox(height: 6),
                      _CountLine(
                        color: _toneBad,
                        label: '错字',
                        value: data?.wrong ?? 0,
                        total: data?.total ?? 0,
                      ),
                      const SizedBox(height: 6),
                      _CountLine(
                        color: _tonePending,
                        label: '待确认',
                        value: data?.pending ?? 0,
                        total: data?.total ?? 0,
                      ),
                      const SizedBox(height: 6),
                      _CountLine(
                        color: _toneBlank,
                        label: '空白',
                        value: data?.blank ?? 0,
                        total: data?.total ?? 0,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (hint != null) ...[
              const SizedBox(height: 10),
              Text(
                hint!,
                style: const TextStyle(color: textMuted, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CountLine extends StatelessWidget {
  const _CountLine({
    required this.color,
    required this.label,
    required this.value,
    required this.total,
  });

  final Color color;
  final String label;
  final int value;
  final int total;

  @override
  Widget build(BuildContext context) {
    final ratio = total <= 0 ? 0.0 : value / total;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 46,
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: textMuted),
          ),
        ),
        SizedBox(
          width: 28,
          child: Text(
            '$value',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: verdictNeutral,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
      ],
    );
  }
}

/// 环形正确率
class _Donut extends StatelessWidget {
  const _Donut({
    required this.percent,
    required this.label,
    required this.caption,
  });

  final int? percent;
  final String label;
  final String caption;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 96,
    height: 96,
    child: CustomPaint(
      painter: _DonutPainter(percent),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: forest,
              ),
            ),
            Text(
              caption,
              style: const TextStyle(fontSize: 10, color: textMuted),
            ),
          ],
        ),
      ),
    ),
  );
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.percent);

  final int? percent;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.13;
    final radius = (size.width - stroke) / 2;
    final center = size.center(Offset.zero);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = verdictNeutral;
    canvas.drawCircle(center, radius, base);
    final value = percent;
    if (value == null) return;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = value >= 80 ? _toneOk : (value >= 60 ? _tonePending : _toneBad);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * (value.clamp(0, 100)) / 100,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) => oldDelegate.percent != percent;
}

/// 最近若干组的正确率柱状图
class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.practices});

  final List<PracticeStat> practices;

  @override
  Widget build(BuildContext context) {
    // practices 已按时间倒序，取最近 12 组后翻转成从左到右
    final recent = practices.take(12).toList().reversed.toList();
    if (recent.isEmpty) return const SizedBox.shrink();
    return Panel(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  '最近每组正确率',
                  style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                ),
                const SizedBox(width: 8),
                Text(
                  '共 ${practices.length} 组',
                  style: const TextStyle(color: textMuted, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 104,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final practice in recent)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: _TrendBar(practice: practice),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrendBar extends StatelessWidget {
  const _TrendBar({required this.practice});

  final PracticeStat practice;

  @override
  Widget build(BuildContext context) {
    final percent = practice.accuracy;
    final value = (percent ?? 0) / 100;
    final color = percent == null
        ? _toneBlank
        : (percent >= 80 ? _toneOk : (percent >= 60 ? _tonePending : _toneBad));
    return Tooltip(
      message:
          '${practice.date} ${practice.kind}\n'
          '正确 ${practice.correct} · 错字 ${practice.wrong}'
          ' · 待确认 ${practice.pending} · 空白 ${practice.blank}',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            percent == null ? '—' : '$percent',
            style: const TextStyle(fontSize: 9, color: textMuted),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: FractionallySizedBox(
              alignment: Alignment.bottomCenter,
              heightFactor: percent == null ? 0.04 : value.clamp(0.04, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(4),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            practice.shortDate,
            style: const TextStyle(fontSize: 8, color: textMuted),
          ),
        ],
      ),
    );
  }
}

/// 词语 / 单字明细列表
class _DetailSection extends StatelessWidget {
  const _DetailSection({
    required this.data,
    required this.byChar,
    required this.query,
    required this.visible,
    required this.search,
    required this.onMode,
    required this.onQuery,
    required this.onMore,
  });

  final ChildAnalytics data;
  final bool byChar;
  final String query;
  final int visible;
  final TextEditingController search;
  final ValueChanged<bool> onMode;
  final ValueChanged<String> onQuery;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    if (byChar) {
      final chars = data.chars.where(
        (item) => query.isEmpty || item.char.contains(query),
      );
      for (final item in chars.take(visible)) {
        rows.add(
          _StatRow(
            leading: item.char,
            subtitle: item.phrases.isEmpty ? '—' : item.phrases.take(3).join('、'),
            tally: item,
            lastDate: item.lastDate,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WordAttemptsPage(
                  childId: data.childId,
                  char: item.char,
                ),
              ),
            ),
          ),
        );
      }
    } else {
      final words = data.words.where(
        (item) => query.isEmpty || item.phrase.contains(query),
      );
      for (final item in words.take(visible)) {
        final pinyin = PinyinBook.of(item.phrase).join(' ');
        rows.add(
          _StatRow(
            leading: item.phrase,
            subtitle: pinyin.isEmpty ? '—' : pinyin,
            tally: item,
            lastDate: item.lastDate,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => WordAttemptsPage(
                  childId: data.childId,
                  phrase: item.phrase,
                ),
              ),
            ),
          ),
        );
      }
    }

    final total = byChar
        ? data.chars.where((item) => query.isEmpty || item.char.contains(query)).length
        : data.words.where((item) => query.isEmpty || item.phrase.contains(query)).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          byChar ? '按单字' : '按词语',
          byChar ? '点一个字看它每次写得对不对，以及当时写的笔迹' : '点一个词看它每次写得对不对，以及当时写的笔迹',
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('按词语')),
              ButtonSegment(value: true, label: Text('按单字')),
            ],
            selected: {byChar},
            onSelectionChanged: (value) => onMode(value.first),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: search,
          onChanged: onQuery,
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search, size: 18),
            hintText: byChar ? '搜索汉字' : '搜索词语',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        if (rows.isEmpty)
          const Panel(
            child: ListTile(title: Text('没有匹配的记录。')),
          )
        else
          for (final row in rows) row,
        if (total > rows.length)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton(
              onPressed: onMore,
              child: Text('显示更多（还有 ${total - rows.length} 个）'),
            ),
          ),
      ],
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow({
    required this.leading,
    required this.subtitle,
    required this.tally,
    required this.lastDate,
    required this.onTap,
  });

  /// 词语或汉字本身（列表的主标题）
  final String leading;

  /// 拼音 / 出现过的词语（副标题里的弱化说明）
  final String subtitle;
  final VerdictTally tally;
  final String lastDate;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final percent = tally.accuracy;
    final hasError = tally.wrong > 0 || tally.pending > 0;
    return Panel(
      child: ListTile(
        onTap: onTap,
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.ideographic,
          children: [
            Text(
              leading,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                subtitle,
                style: const TextStyle(color: textMuted, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (hasError)
              const Icon(
                Icons.priority_high_rounded,
                size: 16,
                color: _toneBad,
              ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            spacing: 10,
            runSpacing: 2,
            children: [
              _TallyChip(color: _toneOk, text: '正确 ${tally.correct}'),
              _TallyChip(color: _toneBad, text: '错 ${tally.wrong}'),
              if (tally.pending > 0)
                _TallyChip(
                  color: _tonePending,
                  text: '待确认 ${tally.pending}',
                ),
              if (tally.blank > 0)
                _TallyChip(color: _toneBlank, text: '空白 ${tally.blank}'),
              _TallyChip(
                color: textMuted,
                text: percent == null ? '共 ${tally.total} 次' : '$percent%',
              ),
              if (lastDate.isNotEmpty)
                _TallyChip(
                  color: textMuted,
                  text: '最近 ${lastDate.substring(lastDate.length - 5)}',
                ),
            ],
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

class _TallyChip extends StatelessWidget {
  const _TallyChip({required this.color, required this.text});

  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 4),
      Text(text, style: TextStyle(fontSize: 11.5, color: color)),
    ],
  );
}

/// 某个词语 / 某个字的全部作答记录（时间倒序），带原笔迹
class WordAttemptsPage extends ConsumerStatefulWidget {
  const WordAttemptsPage({
    super.key,
    required this.childId,
    this.phrase,
    this.char,
  }) : assert(phrase != null || char != null, '必须给 phrase 或 char');

  final String childId;
  final String? phrase;
  final String? char;

  @override
  ConsumerState<WordAttemptsPage> createState() => _WordAttemptsPageState();
}

class _WordAttemptsPageState extends ConsumerState<WordAttemptsPage> {
  Future<WordAttempts>? _future;

  String get _title => widget.phrase ?? widget.char ?? '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _future = ref
        .read(apiClientProvider)
        .wordAttempts(
          widget.childId,
          phrase: widget.phrase,
          char: widget.char,
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('「$_title」的练习记录'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: () => setState(_load),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: FutureBuilder<WordAttempts>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('读取失败'),
                          const SizedBox(height: 8),
                          Text(
                            '${snapshot.error}',
                            style: const TextStyle(
                              color: textMuted,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: () => setState(_load),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final data = snapshot.data!;
                if (data.attempts.isEmpty) {
                  return const Center(child: Text('还没有这条记录。'));
                }
                return ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    _AttemptHeader(
                      title: _title,
                      subtitle: widget.phrase != null
                          ? PinyinBook.of(widget.phrase!).join(' ')
                          : _charContext(data.attempts),
                      attempts: data.attempts,
                    ),
                    const SizedBox(height: 12),
                    for (final attempt in data.attempts)
                      _AttemptCard(
                        attempt: attempt,
                        focusChar: widget.char,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 单字视图下，用出现过的词语提示这个字是在哪个词里写的
  String _charContext(List<WordAttempt> attempts) {
    final phrases = <String>{
      for (final attempt in attempts) attempt.phrase,
    }.take(3);
    return phrases.isEmpty ? '' : '出现在：${phrases.join('、')}';
  }
}

class _AttemptHeader extends StatelessWidget {
  const _AttemptHeader({
    required this.title,
    required this.subtitle,
    required this.attempts,
  });

  final String title;
  final String subtitle;
  final List<WordAttempt> attempts;

  @override
  Widget build(BuildContext context) {
    var correct = 0;
    var wrong = 0;
    var pending = 0;
    var blank = 0;
    for (final attempt in attempts) {
      switch (attempt.verdictValue) {
        case Verdict.correct:
          correct++;
        case Verdict.wrong:
          wrong++;
        case Verdict.blank:
          blank++;
        default:
          pending++;
      }
    }
    return Panel(
      color: sage,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                style: const TextStyle(color: textMuted, fontSize: 13),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 14,
              runSpacing: 6,
              children: [
                _TallyChip(color: _toneOk, text: '正确 $correct 次'),
                _TallyChip(color: _toneBad, text: '错 $wrong 次'),
                if (pending > 0)
                  _TallyChip(color: _tonePending, text: '待确认 $pending 次'),
                if (blank > 0)
                  _TallyChip(color: _toneBlank, text: '空白 $blank 次'),
                _TallyChip(color: textMuted, text: '共练 ${attempts.length} 次'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AttemptCard extends StatelessWidget {
  const _AttemptCard({required this.attempt, this.focusChar});

  final WordAttempt attempt;
  final String? focusChar;

  @override
  Widget build(BuildContext context) {
    final verdict = attempt.verdictValue;
    final color = toneColor(verdict);
    final focusIndex = focusChar == null ? null : attempt.phrase.indexOf(focusChar!);
    return Panel(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.event_note_rounded, size: 16, color: textMuted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${attempt.date} · ${attempt.kind}'
                    '${attempt.practiceTotal > 0 ? ' · 第 ${attempt.practiceIndex}/${attempt.practiceTotal} 题' : ''}',
                    style: const TextStyle(color: textMuted, fontSize: 12),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '${verdict?.label ?? '待确认'}'
                    '${attempt.override == null ? '' : ' · 家长订正'}',
                    style: TextStyle(
                      color: color,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var index = 0; index < attempt.cells.length; index++)
                  _InkCell(
                    ink: attempt.cells[index],
                    verdict: index < attempt.cellVerdicts.length
                        ? _verdictOf(attempt.cellVerdicts[index])
                        : verdict,
                    letter: index < attempt.phrase.length
                        ? attempt.phrase[index]
                        : '',
                    highlighted: focusIndex == index,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static Verdict? _verdictOf(String name) {
    for (final item in Verdict.values) {
      if (item.name == name) return item;
    }
    return null;
  }
}

class _InkCell extends StatelessWidget {
  const _InkCell({
    required this.ink,
    required this.verdict,
    required this.letter,
    this.highlighted = false,
  });

  final Ink ink;
  final Verdict? verdict;
  final String letter;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final color = toneColor(verdict);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: highlighted ? forest : color,
              width: highlighted ? 2.5 : 2,
            ),
          ),
          child: InkBoard(ink: ink, size: 84, enabled: false),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              letter,
              style: const TextStyle(fontSize: 12, color: textMuted),
            ),
            const SizedBox(width: 4),
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 3),
            Text(
              verdict?.label ?? '待确认',
              style: TextStyle(fontSize: 11, color: color),
            ),
          ],
        ),
      ],
    );
  }
}
