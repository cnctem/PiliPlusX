import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/retry_interceptor.dart';
import 'package:PiliPlus/http/sponsor_block.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

const _primary = 'https://primary.example';
const _fallback = 'https://fallback.example';
const _segment = {
  'category': 'sponsor',
  'segment': [1, 5],
  'UUID': 'segment-id',
};

ResponseBody _response(
  Object? data, {
  int status = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
    ...?headers,
  },
);

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  FutureOr<ResponseBody> Function(RequestOptions) respond = (_) =>
      _response([]);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/x/frontend/finger/spi') {
      return _response({
        'code': 0,
        'data': {'b_3': 'test-b3', 'b_4': 'test-b4'},
      });
    }
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final adapter = _Adapter();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('sponsor-block-test-');
    Hive.init(dir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.video = await Hive.openBox('video');
    Accounts.account = await Hive.openBox<LoginAccount>('account');
    Request();
    Request.dio
      ..interceptors.clear()
      ..httpClientAdapter = adapter;
    // Finish the anonymous account's initial fingerprint request first.
    expect(Accounts.main, isA<AnonymousAccount>());
    await Future<void>.delayed(Duration.zero);
  });

  setUp(() async {
    await GStorage.setting.clear();
    await Accounts.account.clear();
    await GStorage.setting.putAll({
      SettingBoxKey.blockServer: _primary,
      SettingBoxKey.blockFallbackServer: _fallback,
    });
    Accounts.accountMode[AccountType.main.index] = AnonymousAccount();
    Request.dio.interceptors
      ..clear()
      ..add(AccountManager());
    adapter.requests.clear();
    adapter.respond = (_) => _response([_segment]);
  });

  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('new defaults preserve saved primary and backup addresses', () async {
    await GStorage.setting.clear();
    expect(Pref.blockServer, 'https://bsb.prts.cc');
    expect(Pref.blockFallbackServer, 'https://bsb.mugendaimewtype.com');

    await GStorage.setting.put(
      SettingBoxKey.blockServer,
      'https://www.bsbsb.top',
    );
    await GStorage.setting.put(SettingBoxKey.blockFallbackServer, '');
    expect(Pref.blockServer, 'https://www.bsbsb.top');
    expect(Pref.blockFallbackServer, HttpString.sponsorBlockFallbackBaseUrl);

    await GStorage.setting.put(SettingBoxKey.blockServer, _primary);
    await GStorage.setting.put(SettingBoxKey.blockFallbackServer, _fallback);
    final exported = jsonDecode(GStorage.exportAllSettings());
    expect(exported['setting'][SettingBoxKey.blockServer], _primary);
    expect(exported['setting'][SettingBoxKey.blockFallbackServer], _fallback);
    await GStorage.importAllJsonSettings(exported);
    expect(Pref.blockFallbackServer, _fallback);
  });

  test(
    'successful primary queries keep segment parsing and parameters',
    () async {
      final result = await SponsorBlock.getSkipSegments(
        bvid: 'BVtest',
        cid: 42,
      );
      expect(result.data.single.segment, [1000, 5000]);
      expect(adapter.requests.single.uri.host, 'primary.example');
      expect(adapter.requests.single.queryParameters, {
        'videoID': 'BVtest',
        'cid': 42,
      });
    },
  );

  for (final status in [200, 400, 403, 404, 409, 429]) {
    test('HTTP $status does not trigger fallback', () async {
      adapter.respond = (_) => _response([], status: status);
      final result = await SponsorBlock.getSkipSegments(
        bvid: 'BVtest',
        cid: 42,
      );
      expect(adapter.requests, hasLength(1));
      expect(result.isSuccess, status == 200);
      if (status == 200) expect(result.data, isEmpty);
    });
  }

  for (final status in [500, 502, 503, 504, 599]) {
    test('HTTP $status retries the same query on backup once', () async {
      adapter.respond = (options) => options.uri.host == 'primary.example'
          ? _response('unavailable', status: status)
          : _response([_segment]);
      final result = await SponsorBlock.getSkipSegments(
        bvid: 'BVtest',
        cid: 42,
      );
      expect(result.data.single.uuid, 'segment-id');
      expect(adapter.requests.map((r) => r.uri.host), [
        'primary.example',
        'fallback.example',
      ]);
      expect(
        adapter.requests.last.queryParameters,
        adapter.requests.first.queryParameters,
      );
      expect(adapter.requests.last.headers, adapter.requests.first.headers);
      expect(adapter.requests.last.followRedirects, isTrue);
      expect(
        adapter.requests.first.extra[AccountManager.suppressErrorToastKey],
        isTrue,
      );
      expect(
        adapter.requests.last.extra[AccountManager.suppressErrorToastKey],
        isNull,
      );
    });
  }

  for (final type in [
    DioExceptionType.connectionError,
    DioExceptionType.connectionTimeout,
    DioExceptionType.receiveTimeout,
    DioExceptionType.sendTimeout,
  ]) {
    test('$type falls back after primary transport failure', () async {
      adapter.respond = (options) {
        if (options.uri.host == 'primary.example') {
          throw DioException(requestOptions: options, type: type);
        }
        return _response([_segment]);
      };
      final result = await SponsorBlock.getSkipSegments(
        bvid: 'BVtest',
        cid: 42,
      );
      expect(result.isSuccess, isTrue);
      expect(adapter.requests, hasLength(2));
    });
  }

  test('existing primary retries finish before fallback', () async {
    Request.dio.interceptors.insert(0, RetryInterceptor(Request.dio, 1, 0));
    adapter.respond = (options) {
      if (options.uri.host == 'primary.example') {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      return _response([_segment]);
    };
    expect(
      (await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42)).isSuccess,
      isTrue,
    );
    expect(adapter.requests.map((r) => r.uri.host), [
      'primary.example',
      'primary.example',
      'fallback.example',
    ]);
  });

  for (final fallback in [' $_primary/// ', 'invalid', 'ftp://example.com']) {
    test(
      'invalid or identical backup ($fallback) makes no second request',
      () async {
        await GStorage.setting.put(SettingBoxKey.blockFallbackServer, fallback);
        adapter.respond = (_) => _response('unavailable', status: 503);
        final result = await SponsorBlock.getSkipSegments(
          bvid: 'BVtest',
          cid: 42,
        );
        expect((result as Error).code, 503);
        expect(adapter.requests, hasLength(1));
      },
    );
  }

  for (final value in ['', '   ']) {
    test(
      'empty saved addresses ($value) use defaults and retain fallback',
      () async {
        await GStorage.setting.putAll({
          SettingBoxKey.blockServer: value,
          SettingBoxKey.blockFallbackServer: value,
        });
        adapter.respond = (options) => options.uri.host == 'bsb.prts.cc'
            ? _response('unavailable', status: 503)
            : _response([_segment]);
        final result = await SponsorBlock.getSkipSegments(
          bvid: 'BVtest',
          cid: 42,
        );
        expect(result.isSuccess, isTrue);
        expect(adapter.requests.map((r) => r.uri.host), [
          'bsb.prts.cc',
          'bsb.mugendaimewtype.com',
        ]);
      },
    );
  }

  test('both servers failing returns backup error without looping', () async {
    adapter.respond = (options) => _response(
      options.uri.host,
      status: options.uri.host == 'primary.example' ? 500 : 502,
    );
    final result = await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
    expect((result as Error).code, 502);
    expect(result.toString(), contains('fallback.example'));
    expect(adapter.requests, hasLength(2));
  });

  test('backup transport failure also stops after two attempts', () async {
    adapter.respond = (options) => throw DioException(
      requestOptions: options,
      type: DioExceptionType.receiveTimeout,
    );
    final result = await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
    expect((result as Error).code, -1);
    expect(adapter.requests, hasLength(2));
  });

  test(
    'later queries prefer primary again and leave preferences intact',
    () async {
      adapter.respond = (_) => _response([], status: 503);
      await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
      adapter.respond = (_) => _response([_segment]);
      await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
      expect(adapter.requests.map((r) => r.uri.host), [
        'primary.example',
        'fallback.example',
        'primary.example',
      ]);
      expect(Pref.blockServer, _primary);
      expect(Pref.blockFallbackServer, _fallback);
    },
  );

  test('status, user and port queries all use fallback with their parameters', () async {
    adapter.respond = (options) {
      if (options.uri.host == 'primary.example') {
        // User/status GETs would show a toast if the primary wasn't suppressed.
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      return switch (options.uri.path) {
        '/api/status/uptime' => ResponseBody.fromString('123', 200),
        '/api/userInfo' => _response({
          'viewCount': 10,
          'minutesSaved': 1.5,
          'segmentCount': 2,
        }),
        '/api/portVideo' => _response({'ytbID': 'youtube-id'}),
        _ => throw StateError('Unexpected request: ${options.uri}'),
      };
    };
    expect((await SponsorBlock.uptimeStatus()).isSuccess, isTrue);
    final user = await SponsorBlock.userInfo(['viewCount'], userId: 'user-id');
    expect(user.data.viewCount, 10);
    expect(adapter.requests.last.queryParameters, {
      'userID': 'user-id',
      'values': '["viewCount"]',
    });
    final port = await SponsorBlock.getPortVideo(bvid: 'BVtest', cid: 42);
    expect(port.data, 'youtube-id');
    expect(adapter.requests.last.queryParameters, {
      'videoID': 'BVtest',
      'cid': '42',
    });
    expect(adapter.requests.map((r) => r.uri.host), [
      for (var i = 0; i < 3; i++) ...['primary.example', 'fallback.example'],
    ]);
  });

  test('all POST endpoints stay on the primary when it returns 503', () async {
    adapter.respond = (_) => _response('unavailable', status: 503);
    final results = [
      await SponsorBlock.voteOnSponsorTime(uuid: 'segment-id', type: 1),
      await SponsorBlock.viewedVideoSponsorTime('segment-id'),
      await SponsorBlock.postSkipSegments(
        bvid: 'BVtest',
        cid: 42,
        videoDuration: 10,
        segments: [],
      ),
      await SponsorBlock.postPortVideo(
        bvid: 'BVtest',
        cid: 42,
        ytbId: 'youtube-id',
        videoDuration: 10,
      ),
    ];
    expect(results.every((r) => !r.isSuccess), isTrue);
    expect(adapter.requests, hasLength(4));
    for (final request in adapter.requests) {
      expect(request.method, 'POST');
      expect(request.uri.host, 'primary.example');
      expect(request.extra[AccountManager.suppressErrorToastKey], isNull);
    }
  });

  test(
    'both servers skip account headers and response cookie storage',
    () async {
      final account = LoginAccount(
        BiliCookieJar.fromJson({'DedeUserID': '123', 'bili_jct': 'csrf'}),
        'access-key',
        'refresh-token',
      );
      Accounts.accountMode[AccountType.main.index] = account;
      adapter.respond = (options) => _response(
        [_segment],
        status: options.uri.host == 'primary.example' ? 503 : 200,
        headers: {
          HttpHeaders.setCookieHeader: ['server-cookie=value; Path=/'],
        },
      );
      await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
      for (final request in adapter.requests) {
        expect(request.headers, isNot(contains(HttpHeaders.cookieHeader)));
        expect(request.headers, isNot(contains('referer')));
        expect(request.headers, isNot(contains('x-bili-mid')));
        expect(await account.cookieJar.loadForRequest(request.uri), isEmpty);
      }
      expect(Accounts.account, isEmpty);
    },
  );

  test(
    'account interceptor recognizes both configured addresses directly',
    () async {
      final account = LoginAccount(
        BiliCookieJar.fromJson({'DedeUserID': '123', 'bili_jct': 'csrf'}),
        'access-key',
        'refresh-token',
      );
      Accounts.accountMode[AccountType.main.index] = account;
      adapter.respond = (_) => _response(
        [],
        headers: {
          HttpHeaders.setCookieHeader: ['server-cookie=value; Path=/'],
        },
      );
      for (final server in [_primary, _fallback]) {
        await Request().get('$server/api/skipSegments');
        final request = adapter.requests.last;
        expect(request.headers, isNot(contains(HttpHeaders.cookieHeader)));
        expect(request.headers, isNot(contains('referer')));
        expect(request.headers, isNot(contains('x-bili-mid')));
        expect(await account.cookieJar.loadForRequest(request.uri), isEmpty);
      }
      expect(Accounts.account, isEmpty);
    },
  );

  test(
    'changing servers in flight cannot attach account data or save cookies',
    () async {
      final account = LoginAccount(
        BiliCookieJar.fromJson({'DedeUserID': '123', 'bili_jct': 'csrf'}),
        'access-key',
        'refresh-token',
      );
      Accounts.accountMode[AccountType.main.index] = account;
      final started = Completer<void>();
      final primaryReply = Completer<ResponseBody>();
      final cookieHeaders = {
        HttpHeaders.setCookieHeader: ['server-cookie=value; Path=/'],
      };
      adapter.respond = (options) {
        if (options.uri.host == 'primary.example') {
          started.complete();
          return primaryReply.future;
        }
        return _response([_segment], headers: cookieHeaders);
      };
      final query = SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
      await started.future;
      await GStorage.setting.putAll({
        SettingBoxKey.blockServer: 'https://new-primary.example',
        SettingBoxKey.blockFallbackServer: 'https://new-backup.example',
      });
      primaryReply.complete(
        _response(null, status: 503, headers: cookieHeaders),
      );
      expect((await query).isSuccess, isTrue);
      expect(adapter.requests.map((r) => r.uri.host), [
        'primary.example',
        'fallback.example',
      ]);
      for (final request in adapter.requests) {
        expect(request.headers, isNot(contains(HttpHeaders.cookieHeader)));
        expect(request.headers, isNot(contains('x-bili-mid')));
        expect(await account.cookieJar.loadForRequest(request.uri), isEmpty);
      }
      expect(Accounts.account, isEmpty);
    },
  );

  test(
    'backup changes apply immediately without skipping other APIs',
    () async {
      await GStorage.setting.put(
        SettingBoxKey.blockFallbackServer,
        'https://new.example',
      );
      adapter.respond = (options) => options.uri.host == 'primary.example'
          ? _response('unavailable', status: 503)
          : _response([_segment]);
      await SponsorBlock.getSkipSegments(bvid: 'BVtest', cid: 42);
      expect(adapter.requests.last.uri.host, 'new.example');
      expect(adapter.requests.last.headers, isNot(contains('referer')));

      await GStorage.setting.put(SettingBoxKey.blockFallbackServer, '');
      await Request().get(HttpString.apiBaseUrl);
      expect(adapter.requests.last.headers['referer'], HttpString.baseUrl);
      await Request().get('$_primary.other.example/api/test');
      expect(adapter.requests.last.headers['referer'], HttpString.baseUrl);
    },
  );
}
