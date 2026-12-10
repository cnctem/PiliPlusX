// Reproduce the Android embedder's raw/regular key-event mismatch.
// ignore_for_file: deprecated_member_use

import 'package:PiliPlus/common/widgets/android_undo_shortcuts.dart';
import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:PiliPlus/common/widgets/flutter/text_field/text_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/rich_text_test_utils.dart';

void _dispatch(KeyEvent? event, RawKeyEvent? raw) {
  if (event != null) HardwareKeyboard.instance.handleKeyEvent(event);
  ServicesBinding.instance.keyEventManager.keyMessageHandler!(
    KeyMessage([?event], raw),
  );
}

RawKeyEvent _raw({
  required int keyCode,
  required int scanCode,
  int metaState = 0,
  int deviceId = -1,
  bool up = false,
}) {
  final data = RawKeyEventDataAndroid(
    plainCodePoint: keyCode == 54 ? 122 : 0,
    keyCode: keyCode,
    scanCode: scanCode,
    metaState: metaState,
    deviceId: deviceId,
    flags: 2,
  );
  return up ? RawKeyUpEvent(data: data) : RawKeyDownEvent(data: data);
}

/// The IME sends Ctrl DOWN with metaState=0. The embedder consequently
/// synthesizes Ctrl UP, then omits recreating Ctrl for the virtual Z event.
void _imeShortcut({bool redo = false, bool dropModifiers = true}) {
  const ctrl =
      RawKeyEventDataAndroid.modifierControl |
      RawKeyEventDataAndroid.modifierLeftControl;
  const shift =
      RawKeyEventDataAndroid.modifierShift |
      RawKeyEventDataAndroid.modifierLeftShift;
  _dispatch(
    const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.controlLeft,
      logicalKey: LogicalKeyboardKey.controlLeft,
      timeStamp: Duration.zero,
    ),
    _raw(keyCode: 113, scanCode: 29, metaState: dropModifiers ? 0 : ctrl),
  );
  if (dropModifiers) {
    _dispatch(
      const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.controlLeft,
        logicalKey: LogicalKeyboardKey.controlLeft,
        timeStamp: Duration.zero,
        synthesized: true,
      ),
      null,
    );
  }
  if (redo) {
    _dispatch(
      const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.shiftLeft,
        logicalKey: LogicalKeyboardKey.shiftLeft,
        timeStamp: Duration.zero,
      ),
      _raw(
        keyCode: 59,
        scanCode: 42,
        metaState: dropModifiers ? 0 : ctrl | shift,
      ),
    );
    if (dropModifiers) {
      _dispatch(
        const KeyUpEvent(
          physicalKey: PhysicalKeyboardKey.shiftLeft,
          logicalKey: LogicalKeyboardKey.shiftLeft,
          timeStamp: Duration.zero,
          synthesized: true,
        ),
        null,
      );
    }
  }
  final metaState = ctrl | (redo ? shift : 0);
  _dispatch(
    const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.keyZ,
      logicalKey: LogicalKeyboardKey.keyZ,
      timeStamp: Duration.zero,
    ),
    _raw(keyCode: 54, scanCode: 44, metaState: metaState),
  );
  _dispatch(
    const KeyUpEvent(
      physicalKey: PhysicalKeyboardKey.keyZ,
      logicalKey: LogicalKeyboardKey.keyZ,
      timeStamp: Duration.zero,
    ),
    _raw(keyCode: 54, scanCode: 44, metaState: metaState, up: true),
  );
  if (redo) {
    _dispatch(
      dropModifiers
          ? null
          : const KeyUpEvent(
              physicalKey: PhysicalKeyboardKey.shiftLeft,
              logicalKey: LogicalKeyboardKey.shiftLeft,
              timeStamp: Duration.zero,
            ),
      _raw(keyCode: 59, scanCode: 42, metaState: ctrl, up: true),
    );
  }
  _dispatch(
    dropModifiers
        ? null
        : const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.controlLeft,
            logicalKey: LogicalKeyboardKey.controlLeft,
            timeStamp: Duration.zero,
          ),
    _raw(keyCode: 113, scanCode: 29, up: true),
  );
}

void main() {
  testWidgets(
    'IME undo/redo handles the embedder modifier mismatch in rich fields',
    (
      tester,
    ) async {
      final controller = RichTextEditingController();
      addTearDown(controller.dispose);
      await pumpRichTextField(
        tester,
        controller,
        wrap: (child) => AndroidUndoShortcuts(child: child),
      );
      await typeRichText(tester, controller, 'a');
      await typeRichText(tester, controller, 'b');
      _imeShortcut();
      await tester.pump();
      expectConsistentRichText(controller, 'a');
      _imeShortcut(redo: true);
      await tester.pump();
      expectConsistentRichText(controller, 'ab');
    },
  );

  for (final formField in [false, true]) {
    testWidgets(
      'IME shortcuts work once in ${formField ? 'TextFormField' : 'TextField'}',
      (
        tester,
      ) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        final changes = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AndroidUndoShortcuts(
                child: formField
                    ? TextFormField(
                        controller: controller,
                        autofocus: true,
                        onChanged: changes.add,
                      )
                    : TextField(
                        controller: controller,
                        autofocus: true,
                        onChanged: changes.add,
                      ),
              ),
            ),
          ),
        );
        await tester.pump(historyDelay);
        tester.testTextInput.enterText('a');
        await tester.pump(historyDelay);
        tester.testTextInput.enterText('ab');
        await tester.pump(historyDelay);
        changes.clear();
        _imeShortcut();
        await tester.pump();
        expect(controller.text, 'a');
        expect(changes, ['a']);
        _imeShortcut(redo: true);
        await tester.pump();
        expect(controller.text, 'ab');
        changes.clear();
        _imeShortcut(dropModifiers: false);
        await tester.pump();
        expect(controller.text, 'a');
        expect(changes, ['a']);
      },
    );
  }

  testWidgets('IME undo affects only the currently focused input', (
    tester,
  ) async {
    final first = RichTextEditingController();
    final second = RichTextEditingController();
    final firstFocus = FocusNode();
    final secondFocus = FocusNode();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    addTearDown(firstFocus.dispose);
    addTearDown(secondFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AndroidUndoShortcuts(
            child: Column(
              children: [
                RichTextField(
                  controller: first,
                  focusNode: firstFocus,
                  autofocus: true,
                ),
                RichTextField(controller: second, focusNode: secondFocus),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(historyDelay);
    await typeRichText(tester, first, 'first');
    secondFocus.requestFocus();
    await tester.pump();
    await tester.pump(historyDelay);
    await typeRichText(tester, second, 'second');
    _imeShortcut();
    await tester.pump();
    expectConsistentRichText(second, '');
    expectConsistentRichText(first, 'first');
    firstFocus.requestFocus();
    await tester.pump();
    _imeShortcut();
    await tester.pump();
    expectConsistentRichText(first, '');
  });

  testWidgets(
    'IME adapter ignores ordinary keys, other modifiers and devices',
    (
      tester,
    ) async {
      var invocations = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: AndroidUndoShortcuts(
            child: Actions(
              actions: {
                UndoTextIntent: CallbackAction<UndoTextIntent>(
                  onInvoke: (_) => invocations++,
                ),
              },
              child: const Focus(autofocus: true, child: SizedBox()),
            ),
          ),
        ),
      );
      await tester.pump();
      const ctrl = RawKeyEventDataAndroid.modifierControl;
      _dispatch(null, _raw(keyCode: 54, scanCode: 44));
      _dispatch(
        null,
        _raw(
          keyCode: 54,
          scanCode: 44,
          metaState: ctrl | RawKeyEventDataAndroid.modifierAlt,
        ),
      );
      _dispatch(
        null,
        _raw(
          keyCode: 54,
          scanCode: 44,
          metaState: ctrl | RawKeyEventDataAndroid.modifierMeta,
        ),
      );
      _dispatch(
        null,
        _raw(keyCode: 54, scanCode: 44, metaState: ctrl, deviceId: 1),
      );
      _dispatch(
        null,
        _raw(keyCode: 54, scanCode: 44, metaState: ctrl, up: true),
      );
      expect(invocations, 0);
      _dispatch(null, _raw(keyCode: 54, scanCode: 44, metaState: ctrl));
      expect(invocations, 1);
    },
  );

  testWidgets('IME adapter does not modify a standard read-only input', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    Widget app({bool readOnly = false}) => MaterialApp(
      home: Scaffold(
        body: AndroidUndoShortcuts(
          child: TextField(
            controller: controller,
            autofocus: true,
            readOnly: readOnly,
          ),
        ),
      ),
    );
    await tester.pumpWidget(app());
    await tester.pump(historyDelay);
    tester.testTextInput.enterText('draft');
    await tester.pump(historyDelay);
    await tester.pumpWidget(app(readOnly: true));
    _imeShortcut();
    await tester.pump();
    expect(controller.text, 'draft');
  });
}
