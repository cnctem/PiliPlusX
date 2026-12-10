import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'snapshots preserve all rich metadata without sharing mutable nodes',
    () {
      var offset = 0;
      final nodes = [
        RichTextItem.fromStart('你好🙂'),
        RichTextItem.fromStart('@用户', type: RichTextType.at, id: '123'),
        RichTextItem.fromStart(
          '\uFFFC',
          type: RichTextType.emoji,
          rawText: '[表情]',
          emote: Emote(
            url: 'https://example.com/emote.png',
            width: 22,
            height: 24,
          ),
        ),
        RichTextItem.fromStart(
          '\uFFFC',
          type: RichTextType.vote,
          rawText: '投票标题',
          id: '456',
        ),
        RichTextItem.fromStart('#话题#', type: RichTextType.common, id: '789'),
        RichTextItem.fromStart(
          'α',
          type: RichTextType.latex,
          rawText: r'\alpha',
        ),
      ];
      for (final node in nodes) {
        node.range = TextRange(start: offset, end: offset + node.text.length);
        offset = node.range.end;
      }
      final controller = RichTextEditingController(items: nodes);
      addTearDown(controller.dispose);
      controller.selection = const TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      final snapshot = controller.createSnapshot();
      final originalText = controller.text;
      final originalRawText = controller.rawText;

      nodes[1].id = 'changed';
      nodes[2].emote!
        ..url = 'changed'
        ..height = 999;
      controller
        ..clear()
        ..restoreSnapshot(snapshot);

      expect(controller.text, originalText);
      expect(controller.plainText, originalText);
      expect(controller.rawText, originalRawText);
      expect(controller.items[1].id, '123');
      expect(controller.items[2].rawText, '[表情]');
      expect(controller.items[2].emote!.url, 'https://example.com/emote.png');
      expect(controller.items[2].emote!.height, 24);
      expect(controller.items[3].rawText, '投票标题');
      expect(controller.items[3].id, '456');
      expect(controller.items[4].id, '789');
      expect(controller.items[5].rawText, r'\alpha');
      expect(
        controller.selection,
        const TextSelection(baseOffset: 1, extentOffset: 3),
      );
      expect(controller.newSelection, controller.selection);
      expect(controller.createSnapshot(), snapshot);

      controller.items[2].emote!.width = 999;
      controller.items[0].text = 'changed';
      controller.restoreSnapshot(snapshot);
      expect(controller.items[2].emote!.width, 22);
      expect(controller.plainText, originalText);
    },
  );

  test('restoring notifies once with consistent nodes and editing value', () {
    final controller = RichTextEditingController(
      items: [RichTextItem.fromStart('草稿')],
    );
    addTearDown(controller.dispose);
    controller.selection = const TextSelection.collapsed(offset: 2);
    final snapshot = controller.createSnapshot();
    controller.clear();
    var notifications = 0;
    controller.addListener(() {
      notifications++;
      expect(controller.text, '草稿');
      expect(controller.plainText, controller.text);
      expect(controller.rawText, controller.text);
      expect(controller.items.single.range, const TextRange(start: 0, end: 2));
    });
    controller.restoreSnapshot(snapshot);
    expect(notifications, 1);
  });

  test('restoring metadata with identical text still notifies listeners', () {
    final controller = RichTextEditingController(
      items: [RichTextItem.fromStart('@甲', type: RichTextType.at, id: '1')],
    );
    addTearDown(controller.dispose);
    final snapshot = controller.createSnapshot();
    controller.items.single.id = '2';
    var notifications = 0;
    controller
      ..addListener(() => notifications++)
      ..restoreSnapshot(snapshot);
    expect(controller.items.single.id, '1');
    expect(notifications, 1);
  });

  test('Android history clears composing state in both value and nodes', () {
    final controller = RichTextEditingController(
      items: [RichTextItem.fromStart('ni', type: RichTextType.composing)],
    );
    addTearDown(controller.dispose);
    controller.value = const TextEditingValue(
      text: 'ni',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 0, end: 2),
    );
    final snapshot = controller.createSnapshot().withoutComposing();
    expect(controller.value.composing, const TextRange(start: 0, end: 2));
    expect(controller.items.single.type, RichTextType.composing);
    controller.restoreSnapshot(snapshot);
    expect(controller.value.composing, TextRange.empty);
    expect(controller.items.single.type, RichTextType.text);
    expect(controller.text, 'ni');
  });
}
