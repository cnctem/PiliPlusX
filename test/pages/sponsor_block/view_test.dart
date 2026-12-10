import 'dart:typed_data';

import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/pages/sponsor_block/view.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _openAddress(WidgetTester tester, String title) async {
  await tester.scrollUntilVisible(
    find.text(title),
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
}

Future<void> _openPage(WidgetTester tester) async {
  await tester.pumpWidget(
    const MaterialApp(
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: [Locale('zh', 'CN')],
      home: SponsorBlockPage(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final requests = <RequestOptions>[];
  var primaryUnavailable = false;
  var deferRequests = false;
  final pending = <(RequestOptions, RequestInterceptorHandler)>[];

  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
    GStorage.localCache = await Hive.openBox('localCache', bytes: Uint8List(0));
    GStorage.video = await Hive.openBox('video', bytes: Uint8List(0));
    Request();
    Request.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            if (deferRequests) {
              pending.add((options, handler));
              return;
            }
            final unavailable =
                primaryUnavailable &&
                options.uri.host == Uri.parse(Pref.blockServer).host;
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: unavailable ? 503 : 200,
                data: unavailable
                    ? 'unavailable'
                    : options.uri.path.endsWith('/status/uptime')
                    ? '123'
                    : {
                        'viewCount': 10,
                        'minutesSaved': 1.5,
                        'segmentCount': 2,
                      },
              ),
            );
          },
        ),
      );
  });

  setUp(() async {
    await GStorage.setting.clear();
    requests.clear();
    primaryUnavailable = false;
    deferRequests = false;
    pending.clear();
  });

  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
  });

  testWidgets(
    'backup setting follows primary; backup availability counts as normal',
    (tester) async {
      primaryUnavailable = true;
      await _openPage(tester);
      expect(find.text('正常'), findsOneWidget);
      expect(
        requests.where((r) => r.uri.host == 'bsb.mugendaimewtype.com'),
        hasLength(2),
      );
      await tester.scrollUntilVisible(
        find.text('备用服务器地址'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester.getTopLeft(find.text('服务器地址')).dy,
        lessThan(tester.getTopLeft(find.text('备用服务器地址')).dy),
      );
      expect(find.text(HttpString.sponsorBlockBaseUrl), findsOneWidget);
      expect(find.text(HttpString.sponsorBlockFallbackBaseUrl), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saving either address normalizes and refreshes; cancel preserves values',
    (tester) async {
      await GStorage.setting.put(
        SettingBoxKey.blockServer,
        'https://www.bsbsb.top',
      );
      await _openPage(tester);
      expect(requests, hasLength(2));

      await _openAddress(tester, '备用服务器地址');
      expect(find.text('主服务器故障时用于查询'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField),
        ' https://backup.example/proxy/// ',
      );
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(Pref.blockFallbackServer, 'https://backup.example/proxy');
      expect(Pref.blockServer, 'https://www.bsbsb.top');
      expect(requests, hasLength(4));

      await _openAddress(tester, '服务器地址');
      await tester.enterText(
        find.byType(TextFormField),
        ' https://primary.example/// ',
      );
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(Pref.blockServer, 'https://primary.example');
      expect(Pref.blockFallbackServer, 'https://backup.example/proxy');
      expect(requests, hasLength(6));
      expect(requests.last.uri.host, 'primary.example');

      await _openAddress(tester, '备用服务器地址');
      await tester.enterText(
        find.byType(TextFormField),
        'https://cancelled.example',
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(Pref.blockFallbackServer, 'https://backup.example/proxy');
      expect(requests, hasLength(6));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('both addresses require a valid nonempty HTTP URL', (
    tester,
  ) async {
    await _openPage(tester);
    for (final title in ['服务器地址', '备用服务器地址']) {
      await _openAddress(tester, title);
      for (final value in [
        '',
        '   ',
        'ftp://example.com',
        'https://',
        'example.com',
      ]) {
        await tester.enterText(find.byType(TextFormField), value);
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
        expect(find.text('请输入有效的 HTTP/HTTPS 服务器地址'), findsOneWidget);
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(Pref.blockServer, HttpString.sponsorBlockBaseUrl);
        expect(
          Pref.blockFallbackServer,
          HttpString.sponsorBlockFallbackBaseUrl,
        );
      }
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'late responses from old settings cannot overwrite refreshed status',
    (tester) async {
      await GStorage.setting.putAll({
        SettingBoxKey.blockServer: 'https://old.example',
        SettingBoxKey.blockFallbackServer: 'https://old.example',
      });
      deferRequests = true;
      await _openPage(tester);
      expect(pending, hasLength(2));

      await _openAddress(tester, '服务器地址');
      await tester.enterText(find.byType(TextFormField), 'https://new.example');
      deferRequests = false;
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(4));
      expect(requests.last.uri.host, 'new.example');

      for (final (options, handler) in pending) {
        final status = options.uri.path.endsWith('/status/uptime');
        handler.resolve(
          Response(
            requestOptions: options,
            statusCode: status ? 503 : 200,
            data: status
                ? 'unavailable'
                : {'viewCount': 999, 'minutesSaved': 999, 'segmentCount': 999},
          ),
        );
      }
      pending.clear();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect(find.text('正常'), findsOneWidget);
      expect(find.textContaining('您提交了 2 片段'), findsOneWidget);
      expect(find.textContaining('999'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'resetting either address restores only its own default and refreshes',
    (tester) async {
      await GStorage.setting.putAll({
        SettingBoxKey.blockServer: 'https://custom-primary.example',
        SettingBoxKey.blockFallbackServer: 'https://custom-backup.example',
      });
      await _openPage(tester);

      await _openAddress(tester, '备用服务器地址');
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(Pref.blockFallbackServer, HttpString.sponsorBlockFallbackBaseUrl);
      expect(Pref.blockServer, 'https://custom-primary.example');
      expect(requests, hasLength(4));

      await _openAddress(tester, '服务器地址');
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(Pref.blockServer, HttpString.sponsorBlockBaseUrl);
      expect(Pref.blockFallbackServer, HttpString.sponsorBlockFallbackBaseUrl);
      expect(requests, hasLength(6));
      expect(requests.last.uri.host, 'bsb.prts.cc');
      expect(tester.takeException(), isNull);
    },
  );
}
