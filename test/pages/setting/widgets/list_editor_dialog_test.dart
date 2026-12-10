import 'dart:typed_data';

import 'package:PiliPlus/common/widgets/video_popup_menu.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/pages/setting/dynamics_setting.dart';
import 'package:PiliPlus/pages/setting/reply_setting.dart';
import 'package:PiliPlus/pages/setting/widgets/list_editor_dialog.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
    GStorage.localCache = await Hive.openBox('localCache', bytes: Uint8List(0));
    Accounts.account = await Hive.openBox('account', bytes: Uint8List(0));
  });
  tearDown(Get.reset);
  tearDownAll(Hive.close);

  for (final action in ['标题:a.b', '频道:科技', 'UP主:UP']) {
    testWidgets('卡片快捷屏蔽 $action 保存规则并移除当前条目', (tester) async {
      await GStorage.setting.clear();
      await GStorage.localCache.clear();
      var removed = false;
      final item = HotVideoItemModel.fromJson({
        'title': 'a.b',
        'tname': '科技',
        'duration': 90,
        'owner': {'mid': 100, 'name': 'UP'},
        'stat': <String, dynamic>{},
      });
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: Get.key,
          navigatorObservers: [GetObserver(), FlutterSmartDialog.observer],
          builder: FlutterSmartDialog.init(),
          home: Scaffold(
            body: VideoPopupMenu(
              iconSize: 18,
              videoItem: item,
              onRemove: () => removed = true,
            ),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.more_vert_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本地屏蔽'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(removed, isTrue);
      if (action.startsWith('标题')) {
        expect(Pref.banWordForRecommend, r'a\.b');
        expect(RecommendFilter.filterTitle('a.b'), isTrue);
        expect(RecommendFilter.filterTitle('axb'), isFalse);
      } else if (action.startsWith('频道')) {
        expect(Pref.banWordForZone, '科技');
      } else {
        expect(Pref.recommendBlockedMids, {100: 'UP'});
        expect(GlobalData().recommendBlockedMids, {100: 'UP'});
        expect(RecommendFilter.filterUser(100), isTrue);
      }
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    });
  }

  for (final showAppBar in [true, false]) {
    testWidgets('动态和评论设置支持 showAppBar=$showAppBar 的布局及快捷打开', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: ReplySetting(showAppBar: showAppBar)),
      );
      await tester.pumpAndSettle();
      expect(find.text('线程式评论折叠阈值'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: DynamicsSetting(
            showAppBar: showAppBar,
            autoOpenKeywordFilter: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ListEditorDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('历史非法正则逐条标记，新增非法规则留在输入框', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListEditorDialog(
            title: '关键词',
            initialItems: const ['valid', '['],
            validator: (value) =>
                Pref.isBanWordPatternValid(value) ? null : '规则无效',
            patternValidator: Pref.isBanWordPatternValid,
          ),
        ),
      ),
    );
    expect(find.text('无效的正则表达式'), findsOneWidget);
    final input = find.byType(TextField).first;
    await tester.enterText(input, '(');
    await tester.tap(find.byIcon(Icons.add_circle_outline));
    await tester.pump();
    expect(find.text('规则无效'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('保存会提交正在输入的新规则并返回列表', (tester) async {
    List<String>? result;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: Get.key,
        navigatorObservers: [GetObserver()],
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<List<String>>(
                  context: context,
                  builder: (_) => const ListEditorDialog(
                    title: '关键词',
                    initialItems: ['first'],
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'second');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(result, ['first', 'second']);
    expect(tester.takeException(), isNull);
  });
}
