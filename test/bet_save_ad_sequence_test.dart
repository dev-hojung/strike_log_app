// #320: 내기 게임 전면 광고를 방 생성/참여 시점(bet_start)에서
// 저장 성공 후(game_save)로 이동했는지 검증한다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bowling/features/game/presentation/pages/club_game_summary_page.dart';

void main() {
  group('runSaveSuccessSequence (저장 성공 후 순서)', () {
    Future<List<String>> run({
      required bool isBetGame,
      required bool isHost,
      bool hasRoomId = true,
    }) async {
      final calls = <String>[];
      await runSaveSuccessSequence(
        isBetGame: isBetGame,
        isHost: isHost,
        hasRoomId: hasRoomId,
        emitFinish: () => calls.add('finish'),
        showSnack: () => calls.add('snack'),
        showAd: () async => calls.add('ad'),
      );
      return calls;
    }

    test('내기 방장: finishGame → 스낵바 → 광고 1회 (finishGame이 광고보다 먼저)',
        () async {
      expect(await run(isBetGame: true, isHost: true),
          ['finish', 'snack', 'ad']);
    });

    test('내기 참여자: finishGame 없이 스낵바 → 광고 1회', () async {
      expect(await run(isBetGame: true, isHost: false), ['snack', 'ad']);
    });

    test('내기 방장이지만 roomId 없음: finishGame 생략, 광고 1회', () async {
      expect(await run(isBetGame: true, isHost: true, hasRoomId: false),
          ['snack', 'ad']);
    });

    test('클럽 게임(비내기): 광고 호출 0건', () async {
      expect(await run(isBetGame: false, isHost: true), ['snack']);
      expect(await run(isBetGame: false, isHost: false), ['snack']);
    });

    test('광고가 끝나기 전에 finishGame은 이미 전송되어 있다', () async {
      final calls = <String>[];
      await runSaveSuccessSequence(
        isBetGame: true,
        isHost: true,
        hasRoomId: true,
        emitFinish: () => calls.add('finish'),
        showSnack: () {},
        showAd: () async {
          // 광고 표시 중 시점: finishGame이 이미 나가 있어야 참여자 전환이 막히지 않는다.
          expect(calls, ['finish']);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          calls.add('ad_closed');
        },
      );
      expect(calls, ['finish', 'ad_closed']);
    });
  });

  group('소스 검사 (광고 호출 위치)', () {
    String read(String path) => File(path).readAsStringSync();

    List<File> dartFilesUnderLib() => Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();

    test('lib/ 전체에 bet_start placement와 대기실 광고 코드가 없다', () {
      for (final f in dartFilesUnderLib()) {
        final src = f.readAsStringSync();
        expect(src.contains("'bet_start'"), isFalse, reason: f.path);
        expect(src.contains('_maybeShowBetAd'), isFalse, reason: f.path);
        expect(src.contains('_betAdShown'), isFalse, reason: f.path);
      }
    });

    test('GameRoomPage(대기실)는 AdsService를 참조하지 않는다', () {
      final src =
          read('lib/features/game/presentation/pages/game_room_page.dart');
      expect(src.contains('AdsService'), isFalse);
      expect(src.contains('ads_service.dart'), isFalse);
    });

    test('ClubGameSummaryPage는 game_save 광고를 저장 성공 분기에서만 1회 호출한다',
        () {
      final src = read(
          'lib/features/game/presentation/pages/club_game_summary_page.dart');
      expect('maybeShowInterstitial'.allMatches(src).length, 1);
      expect(src.contains("placement: 'game_save'"), isTrue);
      final successIdx = src.indexOf('if (result.success)');
      final adIdx = src.indexOf('maybeShowInterstitial');
      final trialIdx = src.indexOf('GameSaveErrorType.trialExpired');
      expect(successIdx, greaterThan(0));
      // 성공 분기 안(체험판 만료·실패 처리보다 앞)에 위치
      expect(adIdx, greaterThan(successIdx));
      expect(adIdx, lessThan(trialIdx));
      // 광고 onClose는 화면 전환을 하지 않는다(전환은 gameEnded 처리기 담당)
      expect(src.contains('onClose: () {}'), isTrue);
    });
  });
}
