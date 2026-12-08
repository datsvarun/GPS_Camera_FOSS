import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gps_camera/utils/serial_queue.dart';

void main() {
  group('SerialQueue', () {
    test('operations submitted concurrently never overlap and run in '
        'submission order', () async {
      final queue = SerialQueue();
      final events = <String>[];
      final gates = List.generate(3, (_) => Completer<void>());

      Future<int> op(int i) async {
        events.add('enter-$i');
        await gates[i].future;
        events.add('exit-$i');
        return i;
      }

      // Submit all three "concurrently" (no awaiting between submissions),
      // which is exactly the pattern that would interleave without
      // serialization.
      final f0 = queue.run(() => op(0));
      final f1 = queue.run(() => op(1));
      final f2 = queue.run(() => op(2));

      // Let microtasks/chaining settle. Only the first operation should
      // have been allowed to start.
      await Future<void>.delayed(Duration.zero);
      expect(events, ['enter-0']);

      // Completing op 0 must let it exit and only then allow op 1 to start
      // - never both "enter" events before the first "exit".
      gates[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['enter-0', 'exit-0', 'enter-1']);

      gates[1].complete();
      await Future<void>.delayed(Duration.zero);
      expect(events, ['enter-0', 'exit-0', 'enter-1', 'exit-1', 'enter-2']);

      gates[2].complete();
      final results = await Future.wait([f0, f1, f2]);

      expect(events,
          ['enter-0', 'exit-0', 'enter-1', 'exit-1', 'enter-2', 'exit-2']);
      expect(results, [0, 1, 2]);
    });

    test('each result is delivered to the caller that submitted it, not a '
        'neighbor', () async {
      final queue = SerialQueue();

      final intFuture = queue.run(() async => 42);
      final stringFuture = queue.run(() async => 'hello');
      final boolFuture = queue.run(() async => true);

      expect(await intFuture, 42);
      expect(await stringFuture, 'hello');
      expect(await boolFuture, true);
    });

    test('a throwing operation surfaces its error to its own caller without '
        'poisoning the queue for later operations', () async {
      final queue = SerialQueue();
      final log = <String>[];

      Future<String> okOp(String tag) async {
        log.add('run-$tag');
        return tag;
      }

      Future<void> failingOp() async {
        log.add('run-fail');
        throw StateError('boom');
      }

      final beforeFuture = queue.run(() => okOp('before'));
      final failFuture = queue.run(failingOp);
      final afterFuture = queue.run(() => okOp('after'));

      expect(await beforeFuture, 'before');
      await expectLater(failFuture, throwsA(isA<StateError>()));
      // The operation submitted after the failure must still run and
      // succeed - the queue must not stay stuck on the earlier error.
      expect(await afterFuture, 'after');

      expect(log, ['run-before', 'run-fail', 'run-after']);
    });

    test('submission order is preserved even when later operations would '
        'naturally finish sooner', () async {
      final queue = SerialQueue();
      final order = <String>[];

      Future<void> slow() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        order.add('slow');
      }

      Future<void> fast() async {
        order.add('fast');
      }

      final slowFuture = queue.run(slow);
      final fastFuture = queue.run(fast);

      await Future.wait([slowFuture, fastFuture]);

      // Even though `fast` has no delay, it was submitted second, so it
      // must not run - let alone finish - before `slow` does.
      expect(order, ['slow', 'fast']);
    });
  });
}
