import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/grpc/reply.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/dynamic/dynamics_type.dart';
import 'package:PiliPlus/models/common/search/search_type.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/set_int_adapter.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/user_whitelist.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

Map<String, dynamic> _video({String title = '普通视频', String name = '作者'}) => {
  'aid': 1,
  'title': title,
  'duration': 90,
  'tname': '科技',
  'owner': {'mid': 100, 'name': name},
  'stat': {'view': 1000, 'like': 30},
};

ReplyInfo _reply({String text = '普通评论', String name = '作者', int level = 6}) =>
    ReplyInfo(
      mid: Int64(100),
      member: Member(mid: Int64(100), name: name, level: Int64(level)),
      content: Content(message: text),
      replyControl: ReplyControl(),
    );

Map<String, dynamic> _dynamic({
  String text = '普通动态',
  String? badge,
  bool restricted = false,
  Map<String, dynamic>? orig,
}) => {
  'id_str': '1',
  'type': 'DYNAMIC_TYPE_AV',
  'basic': {'is_only_fans': restricted || badge == '充电专属'},
  'modules': {
    'module_author': {'mid': 100, 'name': '作者'},
    'module_dynamic': {
      'desc': {'text': text},
      'major': restricted
          ? {'type': 'MAJOR_TYPE_BLOCKED', 'blocked': <String, dynamic>{}}
          : {
              'type': 'MAJOR_TYPE_ARCHIVE',
              'archive': {
                'title': '视频',
                if (badge != null) 'badge': {'text': badge},
              },
            },
    },
  },
  'orig': ?orig,
};

DynamicsDataModel _feed(
  Map<String, dynamic> item, {
  DynamicsTabType type = DynamicsTabType.all,
}) => DynamicsDataModel.fromJson({
  'items': [item],
  'has_more': true,
  'offset': 'next',
}, type: type);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  Map<String, dynamic> payload = {};
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('content-filter-test-');
    Hive
      ..init(dir.path)
      ..registerAdapter(SetIntAdapter());
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    GStorage.video = await Hive.openBox('video');
    Request();
    Request.dio.interceptors
      ..clear()
      ..add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response(requestOptions: options, statusCode: 200, data: payload),
            );
          },
        ),
      );
  });
  setUp(() async {
    await GStorage.setting.clear();
    await GStorage.localCache.clear();
    await GStorage.localCache.putAll({
      LocalCacheKey.mixinKey: 'test-mixin-key',
      LocalCacheKey.timeStamp: DateTime.now().millisecondsSinceEpoch,
    });
    GlobalData().blackMids = {};
    GlobalData().whitelistMids = {};
    GlobalData().dynamicsBlockedMids = {};
    RecommendFilter.recommendBlockedMids = {};
    RecommendFilter.rcmdRegExp = [];
    RecommendFilter.rcmdUpNameRegExp = [];
    RecommendFilter.enableFilter = false;
    RecommendFilter.enableUpNameFilter = false;
    RecommendFilter.exemptFilterForFollowed = true;
    RecommendFilter.minDurationForRcmd = 0;
    RecommendFilter.minPlayForRcmd = 0;
    RecommendFilter.minLikeRatioForRecommend = 0;
    RecommendFilter.applyFilterToHotVideos = false;
    RecommendFilter.applyFilterToRankVideos = false;
    RecommendFilter.applyFilterToSearch = false;
    VideoHttp.zoneRegExp = [];
    VideoHttp.enableFilter = false;
    ReplyGrpc.replyBlockedMids = {};
    ReplyGrpc.replyRegExp = [];
    ReplyGrpc.replyUpNameRegExp = [];
    ReplyGrpc.enableFilter = false;
    ReplyGrpc.enableUpNameFilter = false;
    ReplyGrpc.replyMinLevel = 0;
    ReplyGrpc.antiGoodsReply = false;
    ReplyGrpc.blockReplyAtCount = null;
    ReplyGrpc.blockAtOnlyReply = false;
    ReplyGrpc.keepUpOwnerReply = true;
    ReplyGrpc.keepUpTopReply = true;
    ReplyGrpc.keepUpLikeReply = false;
    ReplyGrpc.keepUpReplyReply = false;
    DynamicsDataModel.dynamicsBlockedMids = {};
    DynamicsDataModel.banWordForDyn = [];
    DynamicsDataModel.enableFilter = false;
    DynamicsDataModel.antiGoodsDyn = false;
    DynamicsDataModel.removeBlockedDyn = false;
    DynamicsDataModel.removeOnlyFansVideoDyn = false;
    DynamicsDataModel.removeDynVideoDyn = false;
  });
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test(
    'legacy keywords preserve alternation, groups and independent references',
    () {
      expect(Pref.parseBanWordItems('foo|bar'), ['foo', 'bar']);
      expect(Pref.parseBanWordItems(r'^(foo|bar)$'), [r'^(foo|bar)$']);
      final items = Pref.parseBanWordItems('')..add('first');
      expect(items, [
        'first',
      ]); // Regression: first shortcut append must be mutable.
      final rules = Pref.compileBanWord(
        '(aaa|bbb)\n(.)\\1{9,}\n[\n(?<x>cat)\n(?<x>dog)',
      );
      expect(rules, hasLength(4));
      expect(rules.hasMatch('zzzzzzzzzz'), isTrue);
      expect(rules.hasMatch('DOG'), isTrue);
      expect(rules.hasMatch('unmatched'), isFalse);
      expect(Pref.isBanWordPatternValid('['), isFalse);
      final literal = RegExp.escape('a.b|c');
      expect(Pref.compileBanWord(literal).hasMatch('a.b|c'), isTrue);
      expect(Pref.compileBanWord(literal).hasMatch('axb'), isFalse);
    },
  );

  test(
    'legacy sets and JSON UID maps migrate without losing blacklists',
    () async {
      await GStorage.localCache.put(LocalCacheKey.blackMids, [1, 2]);
      await GStorage.localCache.put(LocalCacheKey.whitelistMids, <int>{3});
      await GStorage.localCache.put(LocalCacheKey.recommendBlockedMids, <int>{
        4,
      });
      await GStorage.localCache.put(LocalCacheKey.replyBlockedMids, {
        '5': '名字',
      });
      expect(Pref.blackMids, {1, 2});
      expect(Pref.whitelistMids, {3: 'UID:3'});
      expect(Pref.recommendBlockedMids, {4: 'UID:4'});
      expect(Pref.replyBlockedMids, {5: '名字'});
      expect(GStorage.localCache.get(LocalCacheKey.recommendBlockedMids), {
        4: 'UID:4',
      });
    },
  );

  test(
    'new lists round trip through settings JSON; old imports retain cache',
    () async {
      Pref.blackMids = {1};
      Pref.dynamicsBlockedMids = {2};
      Pref.whitelistMids = {3: '白名单'};
      Pref.recommendBlockedMids = {4: '推荐'};
      Pref.replyBlockedMids = {5: '评论'};
      await GStorage.localCache.put('temporary', 'do not export');
      await GStorage.setting.put(SettingBoxKey.banWordForRecommend, 'foo\nbar');
      final encoded = GStorage.exportAllSettings();
      expect(
        (jsonDecode(encoded)[GStorage.localCache.name] as Map).containsKey(
          'temporary',
        ),
        isFalse,
      );
      await GStorage.localCache.clear();
      await GStorage.importAllSettings(encoded);
      expect(Pref.blackMids, {1});
      expect(Pref.dynamicsBlockedMids, {2});
      expect(Pref.whitelistMids, {3: '白名单'});
      expect(Pref.recommendBlockedMids, {4: '推荐'});
      expect(Pref.replyBlockedMids, {5: '评论'});
      await GStorage.importAllJsonSettings({'setting': {}, 'video': {}});
      expect(Pref.blackMids, {1});
      expect(Pref.replyBlockedMids, {5: '评论'});
    },
  );

  test(
    'defaults and local search classifications retain the approved behavior',
    () async {
      expect(Pref.applyFilterToHotVideos, isFalse);
      expect(Pref.applyFilterToRankVideos, isFalse);
      expect(Pref.applyFilterToSearch, isFalse);
      expect(Pref.applyFilterToRelatedVideos, isTrue);
      expect(Pref.keepUpOwnerReply, isTrue);
      expect(Pref.keepUpTopReply, isTrue);
      expect(Pref.keepUpLikeReply, isFalse);
      expect(Pref.removeBlockedRcmd, isFalse);
      expect(Pref.removeBlockedDyn, isFalse);
      expect(Pref.replyMinLevel, 0);
      await GStorage.setting.put(SettingBoxKey.searchTypeSort, [
        SearchType.article.index,
        SearchType.media_hk_bangumi.index,
      ]);
      expect(SearchType.activeValues, [
        SearchType.article,
        SearchType.media_hk_bangumi,
      ]);
    },
  );

  test('recommend explicit blocks precede whitelist; followed exemption stays early', () {
    final item = HotVideoItemModel.fromJson(_video());
    GlobalData().whitelistMids = {100: '作者'};
    RecommendFilter.recommendBlockedMids = {100: '作者'};
    expect(RecommendFilter.filterAll(item), isTrue);
    item.isFollowed = true;
    expect(RecommendFilter.filterWithExempt(item), isFalse);
    RecommendFilter.exemptFilterForFollowed = false;
    expect(RecommendFilter.filterWithExempt(item), isTrue);
  });

  test('name rules and search scope differ as in the reference', () {
    RecommendFilter.enableUpNameFilter = true;
    RecommendFilter.rcmdUpNameRegExp = Pref.compileBanWord('作者');
    expect(
      RecommendFilter.filterAll(HotVideoItemModel.fromJson(_video())),
      isTrue,
    );
    RecommendFilter.applyFilterToSearch = true;
    expect(RecommendFilter.searchShouldRemove(100, '普通视频'), isFalse);
    RecommendFilter.recommendBlockedMids = {100: '作者'};
    expect(RecommendFilter.searchShouldRemove(100, '普通视频'), isTrue);
    RecommendFilter.applyFilterToSearch = false;
    expect(RecommendFilter.searchShouldRemove(100, '普通视频'), isFalse);
  });

  test('adding white entries retains conflicting explicit lists', () {
    Pref.recommendBlockedMids = {100: '作者'};
    Pref.replyBlockedMids = {100: '作者'};
    UserWhitelist.add(mid: 100, name: ' 作者 ');
    expect(Pref.whitelistMids, {100: '作者'});
    expect(Pref.recommendBlockedMids, {100: '作者'});
    expect(Pref.replyBlockedMids, {100: '作者'});
    GlobalData().blackMids = {100, 200};
    expect([100, 200].whereNotBlocked((mid) => mid), [100]);
  });

  test('comment explicit blocks, white, global black and owner exemptions', () {
    final item = _reply(text: '命中');
    ReplyGrpc.replyRegExp = Pref.compileBanWord('命中');
    ReplyGrpc.enableFilter = true;
    expect(ReplyGrpc.needRemoveGrpc(item), isTrue);
    expect(ReplyGrpc.needRemoveGrpc(item, upMid: Int64(100)), isFalse);
    GlobalData().blackMids = {100};
    expect(ReplyGrpc.needRemoveGrpc(item, upMid: Int64(100)), isTrue);
    GlobalData().whitelistMids = {100: '作者'};
    expect(ReplyGrpc.needRemoveGrpc(item), isFalse);
    ReplyGrpc.replyBlockedMids = {100: '作者'};
    expect(ReplyGrpc.needRemoveGrpc(item), isTrue);
  });

  test('comment name and level filters honor top/like/reply but not goods', () {
    final item = _reply(name: '名称命中', level: 1);
    ReplyGrpc.replyUpNameRegExp = Pref.compileBanWord('名称命中');
    ReplyGrpc.enableUpNameFilter = true;
    expect(ReplyGrpc.needRemoveGrpc(item), isTrue);
    ReplyGrpc.replyMinLevel = 3;
    item.replyControl.isUpTop = true;
    expect(ReplyGrpc.needRemoveGrpc(item), isFalse);
    item.replyControl.isUpTop = false;
    item.replyControl.upLike = true;
    expect(ReplyGrpc.needRemoveGrpc(item), isTrue);
    ReplyGrpc.keepUpLikeReply = true;
    expect(ReplyGrpc.needRemoveGrpc(item), isFalse);
    item.replyControl.upLike = false;
    item.replyControl.upReply = true;
    ReplyGrpc.keepUpReplyReply = true;
    expect(ReplyGrpc.needRemoveGrpc(item), isFalse);
    ReplyGrpc.antiGoodsReply = true;
    item.content.message = Constants.goodsUrlPrefix;
    expect(ReplyGrpc.needRemoveGrpc(item), isTrue);
  });

  test(
    'dynamic explicit blocks precede white, with UP page scope preserved',
    () {
      GlobalData().whitelistMids = {100: '作者'};
      DynamicsDataModel.dynamicsBlockedMids = {100};
      expect(_feed(_dynamic()).items, isEmpty);
      expect(_feed(_dynamic(), type: DynamicsTabType.up).items, hasLength(1));
      DynamicsDataModel.dynamicsBlockedMids = {};
      DynamicsDataModel.banWordForDyn = Pref.compileBanWord('普通');
      DynamicsDataModel.enableFilter = true;
      expect(_feed(_dynamic()).items, hasLength(1));
    },
  );

  test(
    'dynamic filtering covers forwards, restricted posts and video badges',
    () {
      DynamicsDataModel.banWordForDyn = Pref.compileBanWord('屏蔽');
      DynamicsDataModel.enableFilter = true;
      expect(_feed(_dynamic(orig: _dynamic(text: '屏蔽'))).items, isEmpty);
      DynamicsDataModel.enableFilter = false;
      DynamicsDataModel.removeBlockedDyn = true;
      expect(_feed(_dynamic(restricted: true)).items, isEmpty);
      DynamicsDataModel.removeOnlyFansVideoDyn = true;
      expect(_feed(_dynamic(orig: _dynamic(badge: '充电专属'))).items, isEmpty);
      DynamicsDataModel.removeDynVideoDyn = true;
      final feed = _feed(_dynamic(badge: '动态视频'));
      expect(feed.items, isEmpty);
      expect(feed.loadNext, isTrue);
      expect(feed.offset, 'next');
      expect(
        _feed(_dynamic(badge: '动态视频'), type: DynamicsTabType.up).items,
        hasLength(1),
      );
    },
  );

  test(
    'HTTP hot/rank toggles control full filtering while zones stay active',
    () async {
      payload = {
        'code': 0,
        'data': {
          'list': [_video()],
        },
      };
      GlobalData().blackMids = {100};
      expect((await VideoHttp.hotVideoList(pn: 1, ps: 20)).data, hasLength(1));
      RecommendFilter.applyFilterToHotVideos = true;
      expect((await VideoHttp.hotVideoList(pn: 1, ps: 20)).data, isEmpty);
      GlobalData().whitelistMids = {100: '作者'};
      expect((await VideoHttp.hotVideoList(pn: 1, ps: 20)).data, hasLength(1));
      GlobalData().whitelistMids = {};
      expect((await VideoHttp.getRankVideoList(0)).data, hasLength(1));
      RecommendFilter.applyFilterToRankVideos = true;
      expect((await VideoHttp.getRankVideoList(0)).data, isEmpty);
      RecommendFilter.applyFilterToHotVideos = false;
      VideoHttp.zoneRegExp = Pref.compileBanWord('科技');
      VideoHttp.enableFilter = true;
      expect((await VideoHttp.hotVideoList(pn: 1, ps: 20)).data, isEmpty);
    },
  );

  test(
    'App unavailable toggle, whitelist and structural ad filtering',
    () async {
      final item = {
        'param': '1',
        'card_goto': 'av',
        'can_play': 0,
        'title': '视频',
        'cover_left_text_1': '1000',
        'cover_left_text_2': '100',
        'args': {'up_id': 100, 'up_name': '作者', 'tname': '科技'},
      };
      payload = {
        'code': 0,
        'data': {
          'items': [item],
        },
      };
      final initial = await VideoHttp.rcmdVideoListApp(freshIdx: 0);
      expect(initial.data, hasLength(1));
      expect(initial.data.single.tname, '科技');
      await GStorage.setting.put(SettingBoxKey.removeBlockedRcmd, true);
      expect((await VideoHttp.rcmdVideoListApp(freshIdx: 0)).data, isEmpty);
      GlobalData().whitelistMids = {100: '作者'};
      expect(
        (await VideoHttp.rcmdVideoListApp(freshIdx: 0)).data,
        hasLength(1),
      );
      item['card_goto'] = 'ad_av';
      expect((await VideoHttp.rcmdVideoListApp(freshIdx: 0)).data, isEmpty);
    },
  );
}
