import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/rich_text_test_utils.dart';

void main() {
  testWidgets(
    'hardware undo/redo restores rich text and calls onChanged once',
    (
      tester,
    ) async {
      final controller = RichTextEditingController();
      addTearDown(controller.dispose);
      final changes = <String>[];
      await pumpRichTextField(tester, controller, onChanged: changes.add);
      await typeRichText(tester, controller, '你好🙂');
      await typeRichText(tester, controller, '世界');
      changes.clear();

      await sendUndoShortcut(tester);
      expectConsistentRichText(controller, '你好🙂');
      expect(controller.rawText, '你好🙂');
      expect(controller.selection.extentOffset, '你好🙂'.length);
      expect(changes, ['你好🙂']);
      await sendUndoShortcut(tester, redo: true);
      expectConsistentRichText(controller, '你好🙂世界');
      expect(changes, ['你好🙂', '你好🙂世界']);
    },
  );

  testWidgets('deleting a mention then undoing restores its ID and selection', (
    tester,
  ) async {
    var mentions = 0;
    final controller = RichTextEditingController(
      items: [RichTextItem.fromStart('@用户', type: RichTextType.at, id: '42')],
      onMention: () => mentions++,
    );
    addTearDown(controller.dispose);
    await pumpRichTextField(tester, controller);
    applyRichTextDelta(
      tester,
      TextEditingDeltaDeletion(
        oldText: controller.text,
        deletedRange: TextRange(start: 0, end: controller.text.length),
        selection: const TextSelection.collapsed(offset: 0),
        composing: TextRange.empty,
      ),
    );
    await tester.pump(historyDelay);
    expectConsistentRichText(controller, '');
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, '@用户');
    expect(controller.items.single.id, '42');
    expect(controller.items.single.type, RichTextType.at);
    expect(controller.rawText, '@用户');
    expect(mentions, 0);
  });

  testWidgets(
    'replacement, clear and branching after undo keep history valid',
    (
      tester,
    ) async {
      final controller = RichTextEditingController();
      addTearDown(controller.dispose);
      await pumpRichTextField(tester, controller);
      await typeRichText(tester, controller, 'abcdef');
      applyRichTextDelta(
        tester,
        const TextEditingDeltaReplacement(
          oldText: 'abcdef',
          replacementText: '粘贴',
          replacedRange: TextRange(start: 1, end: 5),
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange.empty,
        ),
      );
      await tester.pump(historyDelay);
      expectConsistentRichText(controller, 'a粘贴f');
      controller.clear();
      await tester.pump(historyDelay);
      await sendUndoShortcut(tester);
      expectConsistentRichText(controller, 'a粘贴f');
      await sendUndoShortcut(tester);
      expectConsistentRichText(controller, 'abcdef');
      await typeRichText(tester, controller, '!');
      await sendUndoShortcut(tester, redo: true);
      expectConsistentRichText(controller, 'abcdef!');
    },
  );

  testWidgets('Android composing history restores committed node types', (
    tester,
  ) async {
    final controller = RichTextEditingController();
    addTearDown(controller.dispose);
    await pumpRichTextField(tester, controller);
    applyRichTextDelta(
      tester,
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: 'ni',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await tester.pump(historyDelay);
    applyRichTextDelta(
      tester,
      const TextEditingDeltaReplacement(
        oldText: 'ni',
        replacementText: '你',
        replacedRange: TextRange(start: 0, end: 2),
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );
    await tester.pump(historyDelay);
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, 'ni');
    expect(controller.value.composing, TextRange.empty);
    expect(controller.items.every((item) => !item.isComposing), isTrue);
    await sendUndoShortcut(tester, redo: true);
    expectConsistentRichText(controller, '你');
  });

  testWidgets('selection changes do not add steps and empty history is safe', (
    tester,
  ) async {
    final controller = RichTextEditingController();
    addTearDown(controller.dispose);
    await pumpRichTextField(tester, controller);
    await sendUndoShortcut(tester);
    await sendUndoShortcut(tester, redo: true);
    expectConsistentRichText(controller, '');
    await typeRichText(tester, controller, 'abc');
    controller.selection = const TextSelection.collapsed(offset: 1);
    await tester.pump(historyDelay);
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, '');
  });

  testWidgets('continuous typing coalesces into a single undo step', (
    tester,
  ) async {
    final controller = RichTextEditingController();
    addTearDown(controller.dispose);
    await pumpRichTextField(tester, controller);
    applyRichTextDelta(
      tester,
      const TextEditingDeltaInsertion(
        oldText: '',
        textInserted: 'a',
        insertionOffset: 0,
        selection: TextSelection.collapsed(offset: 1),
        composing: TextRange.empty,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    applyRichTextDelta(
      tester,
      const TextEditingDeltaInsertion(
        oldText: 'a',
        textInserted: 'b',
        insertionOffset: 1,
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange.empty,
      ),
    );
    await tester.pump(historyDelay);
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, '');
    await sendUndoShortcut(tester, redo: true);
    expectConsistentRichText(controller, 'ab');
  });

  testWidgets(
    'replacing controllers resets history and detaches old listeners',
    (
      tester,
    ) async {
      final oldController = RichTextEditingController();
      final newController = RichTextEditingController();
      addTearDown(oldController.dispose);
      addTearDown(newController.dispose);
      await pumpRichTextField(tester, oldController);
      await typeRichText(tester, oldController, 'old');
      await pumpRichTextField(tester, newController);
      await typeRichText(tester, newController, 'new');
      oldController.clear();
      await sendUndoShortcut(tester);
      expectConsistentRichText(newController, '');
      await sendUndoShortcut(tester);
      expectConsistentRichText(newController, '');
      await tester.pumpWidget(const SizedBox.shrink());
      newController.clear();
      await tester.pump(historyDelay);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('read-only and disabled fields cannot undo existing edits', (
    tester,
  ) async {
    final controller = RichTextEditingController();
    addTearDown(controller.dispose);
    await pumpRichTextField(tester, controller);
    await typeRichText(tester, controller, 'draft');
    await pumpRichTextField(tester, controller, readOnly: true);
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, 'draft');
    await pumpRichTextField(tester, controller, enabled: false);
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, 'draft');
  });

  testWidgets('macOS continues to use Command-Z and Command-Shift-Z', (
    tester,
  ) async {
    final controller = RichTextEditingController();
    addTearDown(controller.dispose);
    await pumpRichTextField(tester, controller);
    await typeRichText(tester, controller, 'draft');
    await sendUndoShortcut(tester);
    expectConsistentRichText(controller, '');
    await sendUndoShortcut(tester, redo: true);
    expectConsistentRichText(controller, 'draft');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
