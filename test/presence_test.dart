import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ll_love_learn/domain.dart';
import 'package:ll_love_learn/presence.dart';
import 'package:ll_love_learn/remote.dart';

void main() {
  testWidgets('心跳上报里带着「在不在默写页」', (tester) async {
    final reports = <PresenceReport>[];
    final presence = PracticePresence(
      report: (report) async => reports.add(report),
      heartbeat: const Duration(hours: 1),
    );
    addTearDown(presence.stop);

    presence.start('p1');
    await tester.pump();
    expect(reports, isNotEmpty);
    expect(reports.last.practiceId, 'p1');
    expect(reports.last.inPractice, isTrue);
    expect(reports.last.done, isFalse);
    expect(reports.last.date, day(DateTime.now()));

    // 落笔后会上报笔画数（落笔上报有 2 秒节流，这里直接触发一次）
    presence.stroke();
    presence.flushNow();
    await tester.pump();
    expect(reports.last.strokes, greaterThan(0));

    // 返回首页：立刻再报一次，状态翻成「不在练习」
    presence.stop();
    await tester.pump();
    expect(reports.last.inPractice, isFalse);
    expect(reports.last.practiceId, isNull);
    expect(reports.last.done, isFalse);
  });

  testWidgets('提交后上报 done，服务端据此显示今天已完成', (tester) async {
    final reports = <PresenceReport>[];
    final presence = PracticePresence(
      report: (report) async => reports.add(report),
      heartbeat: const Duration(hours: 1),
    );
    presence.start('p2');
    await tester.pump();
    presence.finish();
    await tester.pump();
    expect(reports.last.done, isTrue);
    expect(reports.last.inPractice, isFalse);
    // finish 之后计时器停掉，不会再有周期性上报
    final count = reports.length;
    await tester.pump(const Duration(seconds: 5));
    expect(reports.length, count);
  });

  test('paused 状态的中文文案', () {
    expect(
      ChildPresence.fromJson({
        'state': 'paused',
        'in_practice': false,
      }).label,
      '没在练习（已回到首页）',
    );
    expect(
      ChildPresence.fromJson({'state': 'paused'}).label,
      '没在练习（已回到首页）',
    );
  });

  test('上报体里带 in_practice，默认 true', () {
    expect(
      const PresenceReport(date: '2026-11-27').toJson()['in_practice'],
      isTrue,
    );
    expect(
      const PresenceReport(
        date: '2026-11-27',
        inPractice: false,
      ).toJson()['in_practice'],
      isFalse,
    );
  });

  test('练习页默认没有上报器（手机端/测试不采集）', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(presenceProvider), isNull);
  });
}
