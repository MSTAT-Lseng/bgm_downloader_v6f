// BgmCore
// Shared gesture preferences for the native player.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LongPressPlaybackRate {
  x1_5(1.5, '1.5 倍'),
  x2(2, '2 倍'),
  x3(3, '3 倍');

  const LongPressPlaybackRate(this.rate, this.displayTitle);

  static const defaultRate = x2;
  final double rate;
  final String displayTitle;

  static LongPressPlaybackRate? fromValue(Object? value) =>
      values.where((option) => option.rate == value).firstOrNull;
}

enum DoubleTapSeekDuration {
  seconds10(10),
  seconds20(20),
  seconds30(30),
  seconds45(45),
  seconds90(90);

  const DoubleTapSeekDuration(this.seconds);

  static const defaultDuration = seconds10;
  final int seconds;
  String get displayTitle => '$seconds 秒';

  static DoubleTapSeekDuration? fromValue(Object? value) =>
      values.where((option) => option.seconds == value).firstOrNull;
}

enum ConcurrentDownloadLimit {
  one(1),
  three(3),
  five(5);

  const ConcurrentDownloadLimit(this.count);

  static const defaultLimit = three;
  final int count;
  String get displayTitle => '$count 个';

  static ConcurrentDownloadLimit? fromValue(Object? value) => value is int
      ? values.where((option) => option.count == value).firstOrNull
      : null;
}

/// The player, downloads, Settings and imports observe the same saved values.
final class PlaybackPreferences extends ChangeNotifier {
  static final shared = PlaybackPreferences();
  static const _key = 'BgmCore.playback';

  SharedPreferences? _preferences;
  Future<void> _pending = Future.value();
  LongPressPlaybackRate _rate = LongPressPlaybackRate.defaultRate;
  DoubleTapSeekDuration _duration = DoubleTapSeekDuration.defaultDuration;
  ConcurrentDownloadLimit _maxConcurrentDownloads =
      ConcurrentDownloadLimit.defaultLimit;

  PlaybackPreferences({SharedPreferences? preferences}) {
    if (preferences != null) _load(preferences);
  }

  LongPressPlaybackRate get longPressPlaybackRate => _rate;
  DoubleTapSeekDuration get doubleTapSeekDuration => _duration;
  ConcurrentDownloadLimit get maxConcurrentDownloads => _maxConcurrentDownloads;

  /// Load once at startup. Exports also wait for any outstanding menu choice.
  Future<void> prepare() async {
    await _pending;
    await _ensureLoaded();
  }

  Future<void> _ensureLoaded() async {
    if (_preferences == null) _load(await SharedPreferences.getInstance());
  }

  void _load(SharedPreferences preferences) {
    if (_preferences != null) return;
    _preferences = preferences;
    final stored = preferences.get(_key);
    if (stored is! String) return;
    try {
      final json = jsonDecode(stored);
      if (json is! Map<String, dynamic>) return;
      _apply(
        LongPressPlaybackRate.fromValue(json['longPressRate']) ??
            LongPressPlaybackRate.defaultRate,
        DoubleTapSeekDuration.fromValue(json['doubleTapSeekSeconds']) ??
            DoubleTapSeekDuration.defaultDuration,
        ConcurrentDownloadLimit.fromValue(json['maxConcurrentDownloads']) ??
            ConcurrentDownloadLimit.defaultLimit,
      );
    } on FormatException {
      // Keep the defaults if the saved entry is unreadable.
    }
  }

  void _apply(
    LongPressPlaybackRate rate,
    DoubleTapSeekDuration duration,
    ConcurrentDownloadLimit maxConcurrentDownloads,
  ) {
    if (_rate == rate &&
        _duration == duration &&
        _maxConcurrentDownloads == maxConcurrentDownloads) {
      return;
    }
    _rate = rate;
    _duration = duration;
    _maxConcurrentDownloads = maxConcurrentDownloads;
    notifyListeners();
  }

  /// Merge queued changes in order. A single preference write keeps imports
  /// from publishing or persisting only a subset of options.
  Future<bool> update({
    LongPressPlaybackRate? longPressPlaybackRate,
    DoubleTapSeekDuration? doubleTapSeekDuration,
    ConcurrentDownloadLimit? maxConcurrentDownloads,
  }) {
    final write = _pending.then((_) async {
      await _ensureLoaded();
      final rate = longPressPlaybackRate ?? _rate;
      final duration = doubleTapSeekDuration ?? _duration;
      final limit = maxConcurrentDownloads ?? _maxConcurrentDownloads;
      if (rate == _rate &&
          duration == _duration &&
          limit == _maxConcurrentDownloads) {
        return false;
      }
      final value = jsonEncode({
        'longPressRate': rate.rate,
        'doubleTapSeekSeconds': duration.seconds,
        'maxConcurrentDownloads': limit.count,
      });
      final preferences = _preferences!;
      try {
        if (!await preferences.setString(_key, value)) {
          throw StateError('Could not save playback preferences');
        }
      } catch (_) {
        // SharedPreferences mutates its cache before the platform write.
        await preferences.reload();
        rethrow;
      }
      _apply(rate, duration, limit);
      return true;
    });
    _pending = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }
}
