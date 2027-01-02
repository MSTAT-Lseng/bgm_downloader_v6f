// BgmSubjectDetail
// Dominant cover color analysis and adaptive light/dark theme palette
// generation.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Platform-agnostic sRGB color representation in normalized `0...1` channels.
class SubjectRGBAColor {
  final double red;
  final double green;
  final double blue;
  final double alpha;

  SubjectRGBAColor({
    required double red,
    required double green,
    required double blue,
    double alpha = 1.0,
  }) : red = red.clamp(0.0, 1.0),
       green = green.clamp(0.0, 1.0),
       blue = blue.clamp(0.0, 1.0),
       alpha = alpha.clamp(0.0, 1.0);

  const SubjectRGBAColor._raw({
    required this.red,
    required this.green,
    required this.blue,
  }) : alpha = 1.0;

  ui.Color get color =>
      ui.Color.from(alpha: alpha, red: red, green: green, blue: blue);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectRGBAColor &&
            other.red == red &&
            other.green == green &&
            other.blue == blue &&
            other.alpha == alpha;
  }

  @override
  int get hashCode => Object.hash(red, green, blue, alpha);
}

/// Adaptive theme derived from a subject's cover image.
class SubjectThemePalette {
  /// When `true`, the cover is dark-dominant and the detail page locks to
  /// dark mode.
  final bool locksToDarkMode;
  final SubjectRGBAColor lightBackground;
  final SubjectRGBAColor darkBackground;
  final SubjectRGBAColor lightAccent;
  final SubjectRGBAColor darkAccent;
  final SubjectRGBAColor lightButtonBackground;
  final SubjectRGBAColor lightButtonForeground;
  final SubjectRGBAColor darkButtonBackground;
  final SubjectRGBAColor darkButtonForeground;

  const SubjectThemePalette({
    required this.locksToDarkMode,
    required this.lightBackground,
    required this.darkBackground,
    required this.lightAccent,
    required this.darkAccent,
    required this.lightButtonBackground,
    required this.lightButtonForeground,
    required this.darkButtonBackground,
    required this.darkButtonForeground,
  });

  bool _useDark(bool isDark) => locksToDarkMode || isDark;

  ui.Color backgroundColor({required bool isDark}) =>
      (_useDark(isDark) ? darkBackground : lightBackground).color;

  ui.Color accentColor({required bool isDark}) =>
      (_useDark(isDark) ? darkAccent : lightAccent).color;

  ui.Color watchButtonBackgroundColor({required bool isDark}) =>
      (_useDark(isDark) ? darkButtonBackground : lightButtonBackground).color;

  ui.Color watchButtonForegroundColor({required bool isDark}) =>
      (_useDark(isDark) ? darkButtonForeground : lightButtonForeground).color;

  ui.Color primaryTextColor({required bool isDark}) => _useDark(isDark)
      ? const ui.Color.from(alpha: 1.0, red: 0.96, green: 0.96, blue: 0.96)
      : const ui.Color.from(alpha: 1.0, red: 0.08, green: 0.08, blue: 0.08);

  ui.Color secondaryTextColor({required bool isDark}) => _useDark(isDark)
      ? const ui.Color.from(alpha: 0.70, red: 1.0, green: 1.0, blue: 1.0)
      : const ui.Color.from(alpha: 0.64, red: 0.08, green: 0.08, blue: 0.08);

  ui.Color tertiaryTextColor({required bool isDark}) => _useDark(isDark)
      ? const ui.Color.from(alpha: 0.48, red: 1.0, green: 1.0, blue: 1.0)
      : const ui.Color.from(alpha: 0.42, red: 0.08, green: 0.08, blue: 0.08);

  ui.Color metadataPillBackgroundColor({required bool isDark}) =>
      _useDark(isDark)
      ? const ui.Color.from(alpha: 0.14, red: 1.0, green: 1.0, blue: 1.0)
      : const ui.Color.from(alpha: 0.07, red: 0.0, green: 0.0, blue: 0.0);

  ui.Color metadataPillBorderColor({required bool isDark}) => _useDark(isDark)
      ? const ui.Color.from(alpha: 0.20, red: 1.0, green: 1.0, blue: 1.0)
      : const ui.Color.from(alpha: 0.11, red: 0.0, green: 0.0, blue: 0.0);

  ui.Color ratingStarColor({required bool isDark}) => _useDark(isDark)
      ? const ui.Color.from(alpha: 1.0, red: 1.0, green: 0.84, blue: 0.25)
      : const ui.Color.from(alpha: 1.0, red: 0.84, green: 0.56, blue: 0.0);

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SubjectThemePalette &&
            other.locksToDarkMode == locksToDarkMode &&
            other.lightBackground == lightBackground &&
            other.darkBackground == darkBackground &&
            other.lightAccent == lightAccent &&
            other.darkAccent == darkAccent &&
            other.lightButtonBackground == lightButtonBackground &&
            other.lightButtonForeground == lightButtonForeground &&
            other.darkButtonBackground == darkButtonBackground &&
            other.darkButtonForeground == darkButtonForeground;
  }

  @override
  int get hashCode => Object.hash(
    locksToDarkMode,
    lightBackground,
    darkBackground,
    lightAccent,
    darkAccent,
    lightButtonBackground,
    lightButtonForeground,
    darkButtonBackground,
    darkButtonForeground,
  );
}

class _HistogramBucket {
  double weightSum = 0;
  double redSum = 0;
  double greenSum = 0;
  double blueSum = 0;
  double chromaticScore = 0;
  double chromaticWeightSum = 0;
  double chromaticRedSum = 0;
  double chromaticGreenSum = 0;
  double chromaticBlueSum = 0;
}

/// Extracts dominant cover colors and builds accessible light/dark palettes.
abstract final class SubjectCoverColorAnalyzer {
  static const int _bucketCountPerChannel = 10;
  static const int _totalBuckets =
      _bucketCountPerChannel * _bucketCountPerChannel * _bucketCountPerChannel;
  static const int _sampleSize = 48;

  static final Map<Uri, SubjectThemePalette> _paletteCache =
      <Uri, SubjectThemePalette>{};

  static SubjectThemePalette? cachedPalette(Uri url) => _paletteCache[url];

  /// Downsamples [image] to a `48 × 48` sRGB bitmap and extracts its adaptive
  /// theme palette.
  static Future<SubjectThemePalette?> analyzeImage(
    ui.Image image, {
    Uri? cacheKey,
  }) async {
    if (cacheKey != null) {
      final cached = _paletteCache[cacheKey];
      if (cached != null) {
        return cached;
      }
    }

    ui.Picture? picture;
    ui.Image? sampled;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final src = ui.Rect.fromLTWH(
        0,
        0,
        image.width.toDouble(),
        image.height.toDouble(),
      );
      final dst = ui.Rect.fromLTWH(
        0,
        0,
        _sampleSize.toDouble(),
        _sampleSize.toDouble(),
      );
      canvas.drawImageRect(
        image,
        src,
        dst,
        ui.Paint()..filterQuality = ui.FilterQuality.low,
      );
      picture = recorder.endRecording();
      sampled = await picture.toImage(_sampleSize, _sampleSize);
      final byteData = await sampled.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (byteData == null) {
        return null;
      }
      final bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final palette = analyze(
        rgbaBytes: bytes,
        width: _sampleSize,
        height: _sampleSize,
      );
      if (palette != null && cacheKey != null) {
        _paletteCache[cacheKey] = palette;
      }
      return palette;
    } catch (_) {
      return null;
    } finally {
      sampled?.dispose();
      picture?.dispose();
    }
  }

  /// Analyzes tightly packed RGBA8 pixels and returns an adaptive theme
  /// palette.
  static SubjectThemePalette? analyze({
    required Uint8List rgbaBytes,
    required int width,
    required int height,
  }) {
    if (width <= 0 || height <= 0) {
      return null;
    }
    final expectedByteCount = width * height * 4;
    if (rgbaBytes.length < expectedByteCount) {
      return null;
    }

    final buckets = List<_HistogramBucket>.generate(
      _totalBuckets,
      (_) => _HistogramBucket(),
      growable: false,
    );
    var validPixelCount = 0;
    var chromaticPixelCount = 0;
    var lumaSum = 0.0;
    var darkPixelCount = 0;
    final lowerHalfStartY = height ~/ 2;

    for (var y = 0; y < height; y++) {
      final rowWeight = y >= lowerHalfStartY ? 1.25 : 1.0;
      final rowOffset = y * width * 4;
      for (var x = 0; x < width; x++) {
        final offset = rowOffset + x * 4;
        final alpha = rgbaBytes[offset + 3];
        if (alpha < 128) {
          continue;
        }

        final r = rgbaBytes[offset] / 255.0;
        final g = rgbaBytes[offset + 1] / 255.0;
        final b = rgbaBytes[offset + 2] / 255.0;

        final luma = 0.299 * r + 0.587 * g + 0.114 * b;
        lumaSum += luma;
        if (luma < 0.42) {
          darkPixelCount += 1;
        }
        validPixelCount += 1;

        final ri = math.min(
          (r * _bucketCountPerChannel).floor(),
          _bucketCountPerChannel - 1,
        );
        final gi = math.min(
          (g * _bucketCountPerChannel).floor(),
          _bucketCountPerChannel - 1,
        );
        final bi = math.min(
          (b * _bucketCountPerChannel).floor(),
          _bucketCountPerChannel - 1,
        );
        final bucketIndex =
            (ri * _bucketCountPerChannel + gi) * _bucketCountPerChannel + bi;

        final bucket = buckets[bucketIndex];
        bucket.weightSum += rowWeight;
        bucket.redSum += r * rowWeight;
        bucket.greenSum += g * rowWeight;
        bucket.blueSum += b * rowWeight;

        final hsb = _rgbToHSB(r, g, b);
        final isChromatic =
            hsb.s >= 0.16 && hsb.v >= 0.12 && !(hsb.v > 0.94 && hsb.s < 0.10);
        if (isChromatic) {
          chromaticPixelCount += 1;
          final score =
              rowWeight *
              (0.45 + 1.15 * hsb.s) *
              (0.55 + 0.45 * (1.0 - (hsb.v - 0.52).abs()));
          bucket.chromaticScore += score;
          bucket.chromaticWeightSum += rowWeight;
          bucket.chromaticRedSum += r * rowWeight;
          bucket.chromaticGreenSum += g * rowWeight;
          bucket.chromaticBlueSum += b * rowWeight;
        }
      }
    }

    if (validPixelCount == 0) {
      return null;
    }

    final averageLuma = lumaSum / validPixelCount;
    final darkFraction = darkPixelCount / validPixelCount;
    final locksToDarkMode =
        averageLuma < 0.44 || (averageLuma < 0.48 && darkFraction >= 0.60);
    final chromaticFraction = chromaticPixelCount / validPixelCount;

    final ({double r, double g, double b}) dominantRGB;
    if (chromaticFraction >= 0.12) {
      _HistogramBucket? best;
      for (final bucket in buckets) {
        if (best == null || bucket.chromaticScore > best.chromaticScore) {
          best = bucket;
        }
      }
      if (best != null && best.chromaticWeightSum > 0) {
        dominantRGB = (
          r: best.chromaticRedSum / best.chromaticWeightSum,
          g: best.chromaticGreenSum / best.chromaticWeightSum,
          b: best.chromaticBlueSum / best.chromaticWeightSum,
        );
      } else {
        dominantRGB = _fallbackDominantRGB(buckets) ?? (r: 0, g: 0, b: 0);
      }
    } else {
      final fallback = _fallbackDominantRGB(buckets);
      if (fallback == null) {
        return null;
      }
      dominantRGB = fallback;
    }

    final dominant = _rgbToHSB(dominantRGB.r, dominantRGB.g, dominantRGB.b);
    final isAchromatic = dominant.s < 0.08;

    final darkBackground = _makeDarkBackground(
      hue: dominant.h,
      saturation: dominant.s,
      brightness: dominant.v,
      isAchromatic: isAchromatic,
    );
    final lightBackground = _makeLightBackground(
      hue: dominant.h,
      saturation: dominant.s,
      isAchromatic: isAchromatic,
    );
    final darkAccent = _makeDarkAccent(
      hue: dominant.h,
      saturation: dominant.s,
      isAchromatic: isAchromatic,
      background: darkBackground,
    );
    final lightAccent = _makeLightAccent(
      hue: dominant.h,
      saturation: dominant.s,
      isAchromatic: isAchromatic,
      background: lightBackground,
    );
    final darkButton = _makeDarkButtonColors(
      hue: dominant.h,
      saturation: dominant.s,
      isAchromatic: isAchromatic,
      pageBackground: darkBackground,
    );
    final lightButton = _makeLightButtonColors(
      hue: dominant.h,
      saturation: dominant.s,
      brightness: dominant.v,
      isAchromatic: isAchromatic,
    );

    return SubjectThemePalette(
      locksToDarkMode: locksToDarkMode,
      lightBackground: lightBackground,
      darkBackground: darkBackground,
      lightAccent: lightAccent,
      darkAccent: darkAccent,
      lightButtonBackground: lightButton.background,
      lightButtonForeground: lightButton.foreground,
      darkButtonBackground: darkButton.background,
      darkButtonForeground: darkButton.foreground,
    );
  }

  static ({double r, double g, double b})? _fallbackDominantRGB(
    List<_HistogramBucket> buckets,
  ) {
    _HistogramBucket? best;
    for (final bucket in buckets) {
      if (best == null || bucket.weightSum > best.weightSum) {
        best = bucket;
      }
    }
    if (best == null || best.weightSum <= 0) {
      return null;
    }
    return (
      r: best.redSum / best.weightSum,
      g: best.greenSum / best.weightSum,
      b: best.blueSum / best.weightSum,
    );
  }

  /// Computes WCAG 2.1 relative luminance for an sRGB color.
  static double relativeLuminance(SubjectRGBAColor color) {
    final r = _linearizeChannel(color.red);
    final g = _linearizeChannel(color.green);
    final b = _linearizeChannel(color.blue);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  /// Computes WCAG 2.1 contrast ratio between two sRGB colors.
  static double contrastRatio(SubjectRGBAColor a, SubjectRGBAColor b) {
    final l1 = relativeLuminance(a);
    final l2 = relativeLuminance(b);
    final lighter = math.max(l1, l2);
    final darker = math.min(l1, l2);
    return (lighter + 0.05) / (darker + 0.05);
  }

  static SubjectRGBAColor _makeDarkBackground({
    required double hue,
    required double saturation,
    required double brightness,
    required bool isAchromatic,
  }) {
    SubjectRGBAColor color;
    if (isAchromatic) {
      color = SubjectRGBAColor(red: 0.11, green: 0.11, blue: 0.12);
    } else {
      final darkS = (saturation * 0.72).clamp(0.22, 0.52);
      final darkV = (brightness * 0.30).clamp(0.13, 0.21);
      final rgb = _hsbToRGB(hue, darkS, darkV);
      color = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);
    }

    // Enforce low relative luminance so white text achieves >= 9.9:1 contrast.
    var iterations = 0;
    while (relativeLuminance(color) > 0.048 && iterations < 16) {
      color = SubjectRGBAColor(
        red: color.red * 0.88,
        green: color.green * 0.88,
        blue: color.blue * 0.88,
      );
      iterations += 1;
    }
    return color;
  }

  static SubjectRGBAColor _makeLightBackground({
    required double hue,
    required double saturation,
    required bool isAchromatic,
  }) {
    SubjectRGBAColor color;
    if (isAchromatic) {
      color = SubjectRGBAColor(red: 0.96, green: 0.96, blue: 0.97);
    } else {
      final lightS = (saturation * 0.22).clamp(0.07, 0.15);
      final rgb = _hsbToRGB(hue, lightS, 0.96);
      color = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);
    }

    // Enforce high relative luminance so dark text achieves >= 14:1 contrast.
    var iterations = 0;
    while (relativeLuminance(color) < 0.80 && iterations < 16) {
      color = _blend(color, toward: _white, factor: 0.18);
      iterations += 1;
    }
    return color;
  }

  static SubjectRGBAColor _makeDarkAccent({
    required double hue,
    required double saturation,
    required bool isAchromatic,
    required SubjectRGBAColor background,
  }) {
    SubjectRGBAColor color;
    if (isAchromatic) {
      color = SubjectRGBAColor(red: 0.62, green: 0.78, blue: 1.0);
    } else {
      final accentS = (saturation * 0.65).clamp(0.35, 0.62);
      final rgb = _hsbToRGB(hue, accentS, 0.95);
      color = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);
    }

    var iterations = 0;
    while (contrastRatio(color, background) < 5.5 && iterations < 20) {
      color = _blend(color, toward: _white, factor: 0.12);
      iterations += 1;
    }
    return color;
  }

  static SubjectRGBAColor _makeLightAccent({
    required double hue,
    required double saturation,
    required bool isAchromatic,
    required SubjectRGBAColor background,
  }) {
    if (isAchromatic) {
      var color = SubjectRGBAColor(red: 0.08, green: 0.44, blue: 0.86);
      var iterations = 0;
      while (contrastRatio(color, background) < 4.8 && iterations < 20) {
        color = SubjectRGBAColor(
          red: color.red * 0.90,
          green: color.green * 0.90,
          blue: color.blue * 0.90,
        );
        iterations += 1;
      }
      return color;
    }

    final accentS = (saturation * 0.85).clamp(0.55, 0.85);
    var accentV = 0.48;
    var color = _white;
    var iterations = 0;
    do {
      final rgb = _hsbToRGB(hue, accentS, accentV);
      color = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);
      if (contrastRatio(color, background) >= 4.8) {
        break;
      }
      accentV = math.max(accentV - 0.04, 0.08);
      iterations += 1;
    } while (iterations < 20);
    return color;
  }

  static ({SubjectRGBAColor background, SubjectRGBAColor foreground})
  _makeDarkButtonColors({
    required double hue,
    required double saturation,
    required bool isAchromatic,
    required SubjectRGBAColor pageBackground,
  }) {
    if (isAchromatic) {
      final bg = SubjectRGBAColor(red: 0.36, green: 0.38, blue: 0.42);
      return (background: bg, foreground: _white);
    }

    final buttonS = (saturation * 0.78).clamp(0.45, 0.76);
    var buttonV = 0.56;
    var rgb = _hsbToRGB(hue, buttonS, buttonV);
    var background = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);

    while (contrastRatio(background, pageBackground) < 2.2 && buttonV < 0.85) {
      buttonV = math.min(buttonV + 0.04, 0.85);
      rgb = _hsbToRGB(hue, buttonS, buttonV);
      background = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);
    }

    var iterations = 0;
    while (relativeLuminance(background) > 0.23 && iterations < 20) {
      final candidate = SubjectRGBAColor(
        red: background.red * 0.92,
        green: background.green * 0.92,
        blue: background.blue * 0.92,
      );
      if (contrastRatio(candidate, pageBackground) < 2.0) {
        break;
      }
      background = candidate;
      iterations += 1;
    }
    return (background: background, foreground: _white);
  }

  static ({SubjectRGBAColor background, SubjectRGBAColor foreground})
  _makeLightButtonColors({
    required double hue,
    required double saturation,
    required double brightness,
    required bool isAchromatic,
  }) {
    if (isAchromatic) {
      final background = SubjectRGBAColor(red: 0.42, green: 0.44, blue: 0.48);
      return (background: background, foreground: _white);
    }

    final buttonS = (saturation * 0.72).clamp(0.45, 0.68);
    final buttonV = (brightness * 0.92).clamp(0.64, 0.82);
    final rgb = _hsbToRGB(hue, buttonS, buttonV);
    var background = SubjectRGBAColor(red: rgb.r, green: rgb.g, blue: rgb.b);

    var iterations = 0;
    while (relativeLuminance(background) < 0.16 && iterations < 16) {
      background = _blend(background, toward: _white, factor: 0.10);
      iterations += 1;
    }

    iterations = 0;
    while (relativeLuminance(background) > 0.23 && iterations < 20) {
      background = SubjectRGBAColor(
        red: background.red * 0.92,
        green: background.green * 0.92,
        blue: background.blue * 0.92,
      );
      iterations += 1;
    }

    return (background: background, foreground: _white);
  }

  static const SubjectRGBAColor _white = SubjectRGBAColor._raw(
    red: 1.0,
    green: 1.0,
    blue: 1.0,
  );

  static double _linearizeChannel(double value) {
    final clamped = value.clamp(0.0, 1.0);
    if (clamped <= 0.03928) {
      return clamped / 12.92;
    }
    return math.pow((clamped + 0.055) / 1.055, 2.4).toDouble();
  }

  static SubjectRGBAColor _blend(
    SubjectRGBAColor color, {
    required SubjectRGBAColor toward,
    required double factor,
  }) {
    final t = factor.clamp(0.0, 1.0);
    return SubjectRGBAColor(
      red: color.red + (toward.red - color.red) * t,
      green: color.green + (toward.green - color.green) * t,
      blue: color.blue + (toward.blue - color.blue) * t,
      alpha: color.alpha + (toward.alpha - color.alpha) * t,
    );
  }

  static ({double h, double s, double v}) _rgbToHSB(
    double r,
    double g,
    double b,
  ) {
    final maxC = math.max(r, math.max(g, b));
    final minC = math.min(r, math.min(g, b));
    final delta = maxC - minC;

    final v = maxC;
    final s = maxC > 0 ? delta / maxC : 0.0;
    var h = 0.0;

    if (delta > 0) {
      if (maxC == r) {
        h = ((g - b) / delta) % 6.0;
        if (h < 0) {
          h += 6.0;
        }
      } else if (maxC == g) {
        h = ((b - r) / delta) + 2.0;
      } else {
        h = ((r - g) / delta) + 4.0;
      }
      h /= 6.0;
    }
    return (h: h, s: s, v: v);
  }

  static ({double r, double g, double b}) _hsbToRGB(
    double h,
    double s,
    double v,
  ) {
    final clampedS = s.clamp(0.0, 1.0);
    final clampedV = v.clamp(0.0, 1.0);
    final wrappedH = ((h % 1.0) + 1.0) % 1.0;

    final c = clampedV * clampedS;
    final sector = wrappedH * 6.0;
    final x = c * (1.0 - ((sector % 2.0) - 1.0).abs());
    final m = clampedV - c;

    final (double r1, double g1, double b1) = switch (sector) {
      >= 0 && < 1 => (c, x, 0.0),
      >= 1 && < 2 => (x, c, 0.0),
      >= 2 && < 3 => (0.0, c, x),
      >= 3 && < 4 => (0.0, x, c),
      >= 4 && < 5 => (x, 0.0, c),
      _ => (c, 0.0, x),
    };
    return (r: r1 + m, g: g1 + m, b: b1 + m);
  }
}
