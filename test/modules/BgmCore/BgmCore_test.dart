// BgmCore
// Persistence and notification behavior for playback gestures.

import 'package:bgm_downloader/modules/BgmCore/BgmCore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'queued gesture choices persist independently and notify on change',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = PlaybackPreferences();
      addTearDown(preferences.dispose);
      await preferences.prepare();
      expect(preferences.longPressPlaybackRate, LongPressPlaybackRate.x2);
      expect(
        preferences.doubleTapSeekDuration,
        DoubleTapSeekDuration.seconds10,
      );

      var notifications = 0;
      preferences.addListener(() => notifications++);
      final rate = preferences.update(
        longPressPlaybackRate: LongPressPlaybackRate.x3,
      );
      final duration = preferences.update(
        doubleTapSeekDuration: DoubleTapSeekDuration.seconds45,
      );
      await preferences.prepare();
      expect(await rate, isTrue);
      expect(await duration, isTrue);
      expect(
        await preferences.update(
          longPressPlaybackRate: LongPressPlaybackRate.x3,
        ),
        isFalse,
      );
      expect(notifications, 2);

      final restored = PlaybackPreferences();
      addTearDown(restored.dispose);
      await restored.prepare();
      expect(restored.longPressPlaybackRate, LongPressPlaybackRate.x3);
      expect(restored.doubleTapSeekDuration, DoubleTapSeekDuration.seconds45);
    },
  );

  test('invalid stored options fall back independently', () async {
    SharedPreferences.setMockInitialValues({
      'BgmCore.playback': '{"longPressRate":4,"doubleTapSeekSeconds":20}',
    });
    final preferences = PlaybackPreferences();
    addTearDown(preferences.dispose);
    await preferences.prepare();
    expect(preferences.longPressPlaybackRate, LongPressPlaybackRate.x2);
    expect(preferences.doubleTapSeekDuration, DoubleTapSeekDuration.seconds20);
  });

  test('a failed write preserves both options and allows a retry', () async {
    final preferences = PlaybackPreferences(preferences: _FailOnceStorage());
    addTearDown(preferences.dispose);
    var notifications = 0;
    preferences.addListener(() => notifications++);
    Future<bool> save() => preferences.update(
      longPressPlaybackRate: LongPressPlaybackRate.x1_5,
      doubleTapSeekDuration: DoubleTapSeekDuration.seconds90,
    );
    await expectLater(save(), throwsStateError);
    expect(preferences.longPressPlaybackRate, LongPressPlaybackRate.x2);
    expect(preferences.doubleTapSeekDuration, DoubleTapSeekDuration.seconds10);
    expect(notifications, 0);
    expect(await save(), isTrue);
    expect(notifications, 1);
  });
}

class _FailOnceStorage extends Fake implements SharedPreferences {
  var writes = 0;

  @override
  Object? get(String key) => null;

  @override
  Future<bool> setString(String key, String value) async => ++writes > 1;

  @override
  Future<void> reload() async {}
}
