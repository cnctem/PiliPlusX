// Android's raw event is needed here because the embedder can drop the Ctrl
// state of an IME-generated shortcut. Keep the deprecated API in this adapter.
// ignore_for_file: deprecated_member_use

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class AndroidUndoShortcuts extends StatelessWidget {
  const AndroidUndoShortcuts({super.key, required this.child});

  final Widget child;

  KeyEventResult _onKey(FocusNode node, RawKeyEvent event) {
    final data = event.data;
    if (event is! RawKeyDownEvent ||
        data is! RawKeyEventDataAndroid ||
        data.deviceId != -1 ||
        event.logicalKey != LogicalKeyboardKey.keyZ ||
        !data.isControlPressed ||
        data.isAltPressed ||
        data.isMetaPressed) {
      return KeyEventResult.ignored;
    }

    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed &&
        keyboard.isShiftPressed == data.isShiftPressed) {
      // The regular Shortcuts path will handle this event.
      return KeyEventResult.ignored;
    }

    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null ||
        (context.findAncestorWidgetOfExactType<EditableText>()?.readOnly ??
            false)) {
      return KeyEventResult.ignored;
    }
    return data.isShiftPressed
        ? _invoke(context, const RedoTextIntent(SelectionChangedCause.keyboard))
        : _invoke(
            context,
            const UndoTextIntent(SelectionChangedCause.keyboard),
          );
  }

  KeyEventResult _invoke<T extends Intent>(BuildContext context, T intent) {
    final action = Actions.maybeFind<T>(context);
    if (action == null || !action.isEnabled(intent)) {
      return KeyEventResult.ignored;
    }
    Actions.maybeInvoke<T>(context, intent);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) =>
      defaultTargetPlatform == TargetPlatform.android
      ? Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKey: _onKey,
          child: child,
        )
      : child;
}
