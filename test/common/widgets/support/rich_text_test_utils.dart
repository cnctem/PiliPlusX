import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:PiliPlus/common/widgets/flutter/text_field/editable_text.dart'
    as rich;
import 'package:PiliPlus/common/widgets/flutter/text_field/text_field.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const historyDelay = Duration(milliseconds: 600);

Future<void> pumpRichTextField(
  WidgetTester tester,
  RichTextEditingController controller, {
  bool readOnly = false,
  bool enabled = true,
  ValueChanged<String>? onChanged,
  Widget Function(Widget child)? wrap,
}) async {
  final field = RichTextField(
    controller: controller,
    autofocus: true,
    readOnly: readOnly,
    enabled: enabled,
    onChanged: onChanged,
  );
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: wrap?.call(field) ?? field)),
  );
  await tester.pump(historyDelay);
}

void applyRichTextDelta(
  WidgetTester tester,
  TextEditingDelta delta, {
  RichTextEditingController? controller,
}) {
  tester
      .state<rich.EditableTextState>(
        find.byWidgetPredicate(
          (widget) =>
              widget is rich.EditableText &&
              (controller == null || widget.controller == controller),
        ),
      )
      .updateEditingValueWithDeltas([delta]);
}

Future<void> typeRichText(
  WidgetTester tester,
  RichTextEditingController controller,
  String text,
) async {
  applyRichTextDelta(
    tester,
    TextEditingDeltaInsertion(
      oldText: controller.text,
      textInserted: text,
      insertionOffset: controller.selection.extentOffset,
      selection: TextSelection.collapsed(
        offset: controller.selection.extentOffset + text.length,
      ),
      composing: TextRange.empty,
    ),
    controller: controller,
  );
  await tester.pump(historyDelay);
}

Future<void> sendUndoShortcut(WidgetTester tester, {bool redo = false}) async {
  final modifier = defaultTargetPlatform == TargetPlatform.macOS
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  if (redo) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
  if (redo) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

void expectConsistentRichText(
  RichTextEditingController controller,
  String text,
) {
  expect(controller.text, text);
  expect(controller.plainText, text);
  var offset = 0;
  for (final node in controller.items) {
    expect(
      node.range,
      TextRange(start: offset, end: offset + node.text.length),
    );
    offset = node.range.end;
  }
  expect(offset, controller.text.length);
  expect(controller.selection.isValid, isTrue);
  expect(controller.selection.end, lessThanOrEqualTo(controller.text.length));
}
