// BgmSourceParser
// JSON/YAML-compatible dynamic value tree for manifest, storage, and JS bridging.

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// JSON/YAML-compatible dynamic value used for extensible manifest properties,
/// persistent module storage, and JavaScript value bridging.
sealed class SourceValue {
  const SourceValue();

  const factory SourceValue.nullValue() = SourceNullValue;
  const factory SourceValue.bool(bool value) = SourceBoolValue;
  const factory SourceValue.int(int value) = SourceIntValue;
  const factory SourceValue.double(double value) = SourceDoubleValue;
  const factory SourceValue.string(String value) = SourceStringValue;
  factory SourceValue.array(List<SourceValue> value) = SourceArrayValue;
  factory SourceValue.object(Map<String, SourceValue> value) =
      SourceObjectValue;

  bool get isNull => this is SourceNullValue;

  bool? get boolValue => switch (this) {
    SourceBoolValue(:final value) => value,
    _ => null,
  };

  int? get intValue => switch (this) {
    SourceIntValue(:final value) => value,
    SourceDoubleValue(:final value)
        when value.isFinite &&
            value.roundToDouble() == value &&
            value >= -9007199254740992.0 &&
            value <= 9007199254740992.0 =>
      value.toInt(),
    _ => null,
  };

  double? get doubleValue => switch (this) {
    SourceDoubleValue(:final value) => value,
    SourceIntValue(:final value) => value.toDouble(),
    _ => null,
  };

  /// Strict string value (only returns non-null when the underlying scalar is [SourceStringValue]).
  String? get stringValue => switch (this) {
    SourceStringValue(:final value) => value,
    _ => null,
  };

  /// Coerces scalar values (string, int, double, bool) into a string representation.
  /// Useful for YAML fields such as `versionName: 1.0` where unquoted numbers may appear.
  String? get coercedStringValue => switch (this) {
    SourceStringValue(:final value) => value,
    SourceIntValue(:final value) => value.toString(),
    SourceDoubleValue(:final value) =>
      value.isFinite && value.roundToDouble() == value
          ? value.toStringAsFixed(1)
          : value.toString(),
    SourceBoolValue(:final value) => value ? 'true' : 'false',
    SourceNullValue() || SourceArrayValue() || SourceObjectValue() => null,
  };

  List<SourceValue>? get arrayValue => switch (this) {
    SourceArrayValue(:final value) => value,
    _ => null,
  };

  Map<String, SourceValue>? get objectValue => switch (this) {
    SourceObjectValue(:final value) => value,
    _ => null,
  };

  /// Converts a JSON/YAML decoded Dart object graph into a [SourceValue].
  static SourceValue? fromJSONObject(Object? any) {
    if (any == null) return const SourceNullValue();
    if (any is SourceValue) return any;
    if (any is bool) return SourceBoolValue(any);
    if (any is int) return SourceIntValue(any);
    if (any is double) {
      return any.isFinite ? SourceDoubleValue(any) : const SourceNullValue();
    }
    if (any is String) return SourceStringValue(any);
    if (any is List) {
      final converted = <SourceValue>[];
      for (final element in any) {
        final item = fromJSONObject(element);
        if (item == null) return null;
        converted.add(item);
      }
      return SourceArrayValue(converted);
    }
    if (any is Map) {
      final converted = <String, SourceValue>{};
      for (final entry in any.entries) {
        if (entry.key is! String) return null;
        final item = fromJSONObject(entry.value);
        if (item == null) return null;
        converted[entry.key as String] = item;
      }
      return SourceObjectValue(converted);
    }
    return null;
  }

  /// Converts this [SourceValue] into a JSON-encodable Dart object graph.
  Object? toJSONObject() => switch (this) {
    SourceNullValue() => null,
    SourceBoolValue(:final value) => value,
    SourceIntValue(:final value) => value,
    SourceDoubleValue(:final value) => value,
    SourceStringValue(:final value) => value,
    SourceArrayValue(:final value) =>
      value.map((e) => e.toJSONObject()).toList(growable: false),
    SourceObjectValue(:final value) => _sortedMap(value),
  };

  /// Serializes this [SourceValue] to a UTF-8 JSON string suitable for JS bridging.
  String toJSONString() => jsonEncode(toJSONObject());

  /// Decodes a [SourceValue] from a UTF-8 JSON string.
  static SourceValue fromJSONString(String json) {
    final decoded = jsonDecode(json);
    final converted = fromJSONObject(decoded);
    if (converted == null) {
      throw const FormatException('Unsupported SourceValue payload.');
    }
    return converted;
  }

  static Map<String, Object?> _sortedMap(Map<String, SourceValue> map) {
    final sortedKeys = map.keys.toList()..sort();
    return {for (final key in sortedKeys) key: map[key]!.toJSONObject()};
  }
}

final class SourceNullValue extends SourceValue {
  const SourceNullValue();

  @override
  bool operator ==(Object other) => other is SourceNullValue;

  @override
  int get hashCode => 0;

  @override
  String toString() => 'SourceValue.null';
}

final class SourceBoolValue extends SourceValue {
  final bool value;
  const SourceBoolValue(this.value);

  @override
  bool operator ==(Object other) =>
      other is SourceBoolValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'SourceValue.bool($value)';
}

final class SourceIntValue extends SourceValue {
  final int value;
  const SourceIntValue(this.value);

  @override
  bool operator ==(Object other) =>
      other is SourceIntValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'SourceValue.int($value)';
}

final class SourceDoubleValue extends SourceValue {
  final double value;
  const SourceDoubleValue(this.value);

  @override
  bool operator ==(Object other) =>
      other is SourceDoubleValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'SourceValue.double($value)';
}

final class SourceStringValue extends SourceValue {
  final String value;
  const SourceStringValue(this.value);

  @override
  bool operator ==(Object other) =>
      other is SourceStringValue && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'SourceValue.string($value)';
}

final class SourceArrayValue extends SourceValue {
  final List<SourceValue> value;
  SourceArrayValue(List<SourceValue> value) : value = List.unmodifiable(value);

  @override
  bool operator ==(Object other) =>
      other is SourceArrayValue && listEquals(other.value, value);

  @override
  int get hashCode => Object.hashAll(value);

  @override
  String toString() => 'SourceValue.array($value)';
}

final class SourceObjectValue extends SourceValue {
  final Map<String, SourceValue> value;
  SourceObjectValue(Map<String, SourceValue> value)
    : value = Map.unmodifiable(value);

  @override
  bool operator ==(Object other) =>
      other is SourceObjectValue && mapEquals(other.value, value);

  @override
  int get hashCode => Object.hashAllUnordered(
    value.entries.map((e) => Object.hash(e.key, e.value)),
  );

  @override
  String toString() => 'SourceValue.object($value)';
}
