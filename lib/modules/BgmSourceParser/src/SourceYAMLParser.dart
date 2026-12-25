// BgmSourceParser
// Manifest YAML parser backed by `package:yaml`.

import 'package:yaml/yaml.dart';

import 'SourceParserError.dart';
import 'SourceValue.dart';

/// Parses YAML documents into [SourceValue] using `package:yaml`.
abstract final class SourceYAMLParser {
  /// Parses [yamlText] into a [SourceValue].
  /// Throws [SourceParserError.invalidYAML] on syntax or conversion errors.
  static SourceValue parse(String yamlText) {
    final Object? loaded;
    try {
      loaded = loadYaml(yamlText);
    } on YamlException catch (error) {
      final line = (error.span?.start.line ?? 0) + 1;
      throw SourceParserError.invalidYAML(line: line, message: error.message);
    } catch (error) {
      throw SourceParserError.invalidYAML(line: 1, message: error.toString());
    }
    return _convert(loaded, line: 1);
  }

  static SourceValue _convert(Object? node, {required int line}) {
    if (node == null) return const SourceNullValue();
    if (node is YamlScalar) {
      return _convert(node.value, line: node.span.start.line + 1);
    }
    if (node is YamlList) {
      final items = <SourceValue>[];
      for (final element in node.nodes) {
        items.add(_convert(element, line: element.span.start.line + 1));
      }
      return SourceArrayValue(items);
    }
    if (node is YamlMap) {
      final map = <String, SourceValue>{};
      for (final entry in node.nodes.entries) {
        final keyNode = entry.key;
        final valueNode = entry.value;
        final keyLine = keyNode.span.start.line + 1;
        final valLine = valueNode.span.start.line + 1;
        final rawKey = keyNode is YamlScalar ? keyNode.value : keyNode;
        final key = rawKey?.toString();
        if (key == null) {
          throw SourceParserError.invalidYAML(
            line: keyLine,
            message: 'YAML mapping keys must not be null.',
          );
        }
        map[key] = _convert(valueNode, line: valLine);
      }
      return SourceObjectValue(map);
    }
    if (node is bool) return SourceBoolValue(node);
    if (node is int) return SourceIntValue(node);
    if (node is double) {
      return node.isFinite ? SourceDoubleValue(node) : const SourceNullValue();
    }
    if (node is String) return SourceStringValue(node);
    if (node is List) {
      return SourceArrayValue(
        node.map((e) => _convert(e, line: line)).toList(),
      );
    }
    if (node is Map) {
      return SourceObjectValue({
        for (final entry in node.entries)
          entry.key.toString(): _convert(entry.value, line: line),
      });
    }
    return SourceStringValue(node.toString());
  }
}
