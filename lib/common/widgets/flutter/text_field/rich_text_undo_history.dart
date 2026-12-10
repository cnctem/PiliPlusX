import 'package:PiliPlus/common/widgets/flutter/text_field/controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Adapts the rich controller to Flutter's focus and undo/redo handling.
class RichTextUndoHistory extends StatefulWidget {
  const RichTextUndoHistory({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onTriggered,
    required this.child,
    this.enabled = true,
  });

  final RichTextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<RichTextEditingSnapshot> onTriggered;
  final Widget child;
  final bool enabled;

  @override
  State<RichTextUndoHistory> createState() => _RichTextUndoHistoryState();
}

class _RichTextUndoHistoryState extends State<RichTextUndoHistory> {
  late ValueNotifier<RichTextEditingSnapshot> _value;

  @override
  void initState() {
    super.initState();
    _value = ValueNotifier(widget.controller.createSnapshot());
    widget.controller.addListener(_record);
  }

  void _record() => _value.value = widget.controller.createSnapshot();

  @override
  void didUpdateWidget(RichTextUndoHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_record);
      _value.dispose();
      _value = ValueNotifier(widget.controller.createSnapshot());
      widget.controller.addListener(_record);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_record);
    _value.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return UndoHistory<RichTextEditingSnapshot>(
      key: ObjectKey(widget.controller),
      value: _value,
      focusNode: widget.focusNode,
      onTriggered: widget.onTriggered,
      shouldChangeUndoStack: (oldValue, newValue) {
        if (!newValue.editingValue.selection.isValid) return false;
        if (oldValue == null) return true;
        // Match EditableText: Android IMEs also compose non-CJK words.
        if (defaultTargetPlatform != TargetPlatform.android &&
            !newValue.editingValue.composing.isCollapsed) {
          return false;
        }
        return !oldValue.hasSameContent(newValue) ||
            oldValue.editingValue.composing != newValue.editingValue.composing;
      },
      undoStackModifier: (value) =>
          defaultTargetPlatform == TargetPlatform.android
          ? value.withoutComposing()
          : value,
      child: widget.child,
    );
  }
}
