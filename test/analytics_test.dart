import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ll_love_learn/analytics.dart';
import 'package:ll_love_learn/domain.dart';
import 'package:ll_love_learn/pinyin.dart';
import 'package:ll_love_learn/practice.dart';
import 'package:ll_love_learn/remote.dart';
import 'package:material_ui/material_ui.dart';

Map<String, dynamic> tally(int correct, int wrong, [int pending = 0, int blank = 0]) => {
  'total': correct + wrong + pending + blank,
  'correct': correct,
  'wrong': wrong,
  'pending': pending,
  'blank': blank,
  'accuracy': (correct + wrong) == 0 ? null : (100 * correct / (correct + wrong)).round(),
};

ChildAnalytics fixture() => ChildAnalytics.fromJson({
  'child_id': 'c1',
  'child_name': '小梁',
  'today': '2026-11-27',
  'practice_days': 3,
  'totals': tally(14, 3, 1, 2),
  'last': {
    ...tally(4, 1),
    'id': 'p3',
    'date': '2026-11-27',
    'kind': '每日听写',
  },
  'practices': [
    {...tally(4, 1), 'id': 'p3', 'date': '2026-11-27', 'kind': '每日听写'},
    {...tally(5, 2), 'id': 'p2', 'date': '2026-11-26', 'kind': '每日听写'},
    {...tally(5, 0, 1, 2), 'id': 'p1', 'date': '2026-11-25', 'kind': '重点复习'},
  ],
  'words': [
    {
      ...tally(0, 2),
      'phrase': '观察',
      'attempts': 2,
      'last_date': '2026-11-27',
    },
    {
      ...tally(3, 0),
      'phrase': '重叠',
      'attempts': 3,
      'last_date': '2026-11-26',
    },
  ],
  'chars': [
    {
      ...tally(0, 1),
      'char': '察',
      'attempts': 1,
      'last_date': '2026-11-27',
      'phrases': ['观察'],
    },
  ],
});

WordAttempts attemptsFixture() => WordAttempts.fromJson({
  'phrase': '观察',
  'attempts': [
    {
      'date': '2026-11-27',
      'practice_id': 'p3',
      'kind': '每日听写',
      'phrase': '观察',
      'verdict': 'wrong',
      'automatic': 'wrong',
      'override': null,
      'cell_verdicts': ['correct', 'wrong'],
      'cells': [
        [
          [
            [0.1, 0.2, 1],
            [0.3, 0.4, 2],
          ],
        ],
        [
          [
            [0.5, 0.6, 3],
          ],
        ],
      ],
      'practice_index': 2,
      'practice_total': 5,
    },
  ],
});

class _FakeApi extends ApiClient {
  _FakeApi();

  @override
  Future<ChildAnalytics> childAnalytics(String childId) async => fixture();

  @override
  Future<WordAttempts> wordAttempts(
    String childId, {
    String? phrase,
    String? char,
  }) async => attemptsFixture();
}

void main() {
  test('统计 JSON 解析：分层计数、正确率与最近一组', () {
    final data = fixture();
    expect(data.totals.total, 20);
    expect(data.totals.correct, 14);
    expect(data.last!.date, '2026-11-27');
    expect(data.last!.accuracy, 80);
    expect(data.practices, hasLength(3));
    expect(data.practices.first.shortDate, '11-27');
    expect(data.words.first.phrase, '观察');
    expect(data.words.first.wrong, 2);
    expect(data.words.first.accuracy, 0);
    expect(data.chars.single.char, '察');
    expect(data.chars.single.phrases, ['观察']);
  });

  test('笔迹解析成 InkPoint，逐格判定与题号都在', () {
    final attempts = attemptsFixture();
    final attempt = attempts.attempts.single;
    expect(attempt.phrase, '观察');
    expect(attempt.verdictValue, Verdict.wrong);
    expect(attempt.cellVerdicts, ['correct', 'wrong']);
    expect(attempt.cells, hasLength(2));
    expect(attempt.cells.first, hasLength(1));
    expect(attempt.cells.first.first, hasLength(2));
    expect(attempt.cells.first.first.first.x, closeTo(0.1, 1e-9));
    expect(attempt.practiceIndex, 2);
    expect(attempt.practiceTotal, 5);
  });

  testWidgets('家长统计面板：图形 + 文字 + 下钻到笔迹', (tester) async {
    await tester.binding.setSurfaceSize(const Size(880, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() => PinyinBook.load());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [apiClientProvider.overrideWithValue(_FakeApi())],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: ChildAnalyticsPane(childId: 'c1'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 本次练习 / 累计两张卡 + 趋势图
    expect(find.text('本次练习'), findsOneWidget);
    expect(find.text('累计'), findsOneWidget);
    expect(find.text('80%'), findsWidgets);
    expect(find.text('最近每组正确率'), findsOneWidget);

    // 词语列表按错误数排序：观察（错 2）在前
    expect(find.text('观察'), findsOneWidget);
    expect(find.text('错 2'), findsWidgets);

    // 切到按单字
    await tester.tap(find.text('按单字'));
    await tester.pumpAndSettle();
    expect(find.text('察'), findsOneWidget);

    // 点进「察」→ 记录页，带笔迹（田字格）
    await tester.tap(find.text('察'));
    await tester.pumpAndSettle();
    expect(find.text('「察」的练习记录'), findsOneWidget);
    expect(find.byType(InkBoard), findsNWidgets(2));
    expect(find.text('错 1 次'), findsOneWidget);
  });
}
