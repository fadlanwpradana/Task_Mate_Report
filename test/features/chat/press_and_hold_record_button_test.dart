import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:task_mate_v4/features/chat/widgets/press_and_hold_record_button.dart';

void main() {
  testWidgets('release is delivered when recording state rebuilds the parent', (
    tester,
  ) async {
    var started = 0;
    var released = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Center(
            child: PressAndHoldRecordButton(
              label: 'Hold to record',
              isRecording: started > released,
              isEnabled: true,
              onStart: () {
                started++;
                setState(() {});
              },
              onRelease: () => released++,
              onCancel: () {},
            ),
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressAndHoldRecordButton)),
    );
    await tester.pump();
    expect(started, 1);
    await gesture.up();
    await tester.pump();

    expect(released, 1);
  });

  testWidgets('pointer cancellation invokes recording cancellation', (
    tester,
  ) async {
    var canceled = 0;
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: PressAndHoldRecordButton(
            label: 'Hold to record',
            isRecording: false,
            isEnabled: true,
            onStart: _noop,
            onRelease: _noop,
            onCancel: _noop,
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressAndHoldRecordButton)),
    );
    // Replace the cancel callback while preserving the button's state.
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: PressAndHoldRecordButton(
            label: 'Hold to record',
            isRecording: true,
            isEnabled: true,
            onStart: _noop,
            onRelease: _noop,
            onCancel: () => canceled++,
          ),
        ),
      ),
    );
    await gesture.cancel();
    await tester.pump();

    expect(canceled, 1);
  });
}

void _noop() {}
