// Run in YetEaseMusic's patched app with flutter test --dart-define=YETEASE_PEN=true.
import 'package:app/src/rust/api/types.dart';
import 'package:app/src/rust/frb_generated.dart';
import 'package:app/state.dart';
import 'package:app/theme.dart';
import 'package:app/ui/now_playing.dart';
import 'package:app/ui/pages/album_page.dart';
import 'package:app/ui/pages/playlist_page.dart';
import 'package:app/ui/player_bar.dart';
import 'package:app/ui/queue_panel.dart';
import 'package:app/ui/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show Int64List;
import 'package:flutter_test/flutter_test.dart';

const song = SongItem(
  id: 42,
  name: '一首名字特别长的歌 A long song title',
  artists: [ArtistItem(id: 3, name: '歌手')],
  albumId: 4,
  albumName: '专辑',
  durationMs: 186000,
  vip: true,
  local: false,
);
const playlist = PlaylistItem(
  id: 5,
  name: '收藏的长标题歌单',
  creatorName: '歌单作者',
  creatorId: 1,
  trackCount: 1,
  playCount: 12000,
  specialType: 0,
  subscribed: false,
);

class _Api implements RustLibApi {
  final played = <int>[];
  final queueSelections = <int>[];

  @override
  Future<void> crateApiPlaybackPlaySongs({required Int64List ids, required int index}) async => played.add(ids[index].toInt());
  @override
  Future<void> crateApiPlaybackPlayIndex({required int index}) async => queueSelections.add(index);
  @override
  Future<PlaylistDetailInfo> crateApiLibraryPlaylistDetail({required int id}) async =>
      const PlaylistDetailInfo(summary: playlist, description: '歌单简介', tracks: [song]);
  @override
  Future<AlbumPageInfo> crateApiLibraryAlbumDetail({required int id}) async => const AlbumPageInfo(
    album: AlbumCard(id: 4, name: '一张长标题专辑', artistId: 3, artistName: '歌手', publishTimeMs: 1, size: 1),
    songs: [song],
  );
  @override
  Future<ArtistPageInfo> crateApiLibraryArtistDetail({required int id}) async => const ArtistPageInfo(
    artist: ArtistCard(id: 3, name: '歌手', albumCount: 1, songCount: 1, alias: [], followed: false),
    hotSongs: [song],
  );
  @override
  Future<List<LyricItem>> crateApiPlaybackLyrics({required int songId}) async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = _Api();
  setUpAll(() => RustLib.initMock(api: api));

  for (final size in [const Size(266, 960), const Size(375, 720), const Size(960, 266)]) {
    testWidgets('detail pages, tabs, queue and playback at ${size.width} × ${size.height}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      api.played.clear();
      api.queueSelections.clear();
      AppState.I.current.value = song;
      AppState.I.queue.value = [song];
      Future<void> show(Widget child) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(body: child),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await show(const PlaylistPage(id: 5));
      expect(find.text('随机播放'), findsOneWidget);
      final title = find.textContaining('一首名字', findRichText: true);
      await tester.ensureVisible(title);
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(api.played, [42]);
      await show(const AlbumPage(id: 4));
      await show(const ArtistPage(id: 3));

      var tab = 0;
      await show(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Tokens.pageGutter),
          child: UnderlineTabs(tabs: const ['单曲', '歌单', '专辑', '歌手'], index: 0, onChanged: (i) => tab = i),
        ),
      );
      await tester.ensureVisible(find.text('歌手'));
      await tester.tap(find.text('歌手'));
      expect(tab, 3);
      await show(const QueuePanel());
      await tester.tap(find.text(song.name));
      await tester.pumpAndSettle();
      expect(api.queueSelections, [0]);

      await show(NowPlaying(onQueue: () {}));
      expect(find.byTooltip('下一首').hitTestable(), findsOneWidget);
      var openedQueue = false;
      await show(
        Align(
          alignment: Alignment.bottomCenter,
          child: PlayerBar(onQueue: () => openedQueue = true),
        ),
      );
      await tester.tap(find.byTooltip('播放列表'));
      expect(openedQueue, isTrue);
    });
  }
}
