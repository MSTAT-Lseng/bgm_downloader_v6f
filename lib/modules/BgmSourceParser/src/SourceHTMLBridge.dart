// BgmSourceParser
// `package:html`-backed DOM bridge implementing CSS selector queries for JS modules.

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'SourceHTMLBridgeProtocol.dart';
import 'SourceModels.dart';
import 'SourceParserError.dart';

/// Default `package:html`-backed HTML DOM parser factory.
class DartHTMLBridgeFactory implements SourceHTMLBridgeFactory {
  const DartHTMLBridgeFactory();

  @override
  SourceHTMLBridgeSession makeSession() => DartHTMLBridgeSession();
}

class _StoredNode {
  final Node node;
  final String baseURI;

  const _StoredNode(this.node, this.baseURI);
}

/// Per-execution handle table backed by `package:html`.
class DartHTMLBridgeSession implements SourceHTMLBridgeSession {
  final Map<int, _StoredNode> _nodes = {};
  int _nextHandle = 1;

  static final RegExp _whitespacePattern = RegExp(r'\s+');

  int _register(Node node, String baseURI) {
    final handle = _nextHandle++;
    _nodes[handle] = _StoredNode(node, baseURI);
    return handle;
  }

  _StoredNode _lookup(int handle) {
    final stored = _nodes[handle];
    if (stored == null) {
      throw SourceParserError.scriptExecutionFailed(
        function: 'html',
        message: 'Invalid or expired HTML element handle $handle.',
      );
    }
    return stored;
  }

  @override
  int parseDocument({
    required String html,
    required String baseURI,
    required bool asFragment,
  }) {
    final Document doc;
    var effectiveBase = baseURI;
    if (asFragment) {
      doc = Document();
      final body = doc.createElement('body');
      body.innerHtml = html;
      doc.append(body);
    } else {
      doc = html_parser.parse(html);
      // Mirror SwiftSoup: honor `<base href="...">` relative to supplied baseURI.
      final baseEl = doc.querySelector('base[href]');
      final baseHref = baseEl?.attributes['href']?.trim();
      if (baseHref != null && baseHref.isNotEmpty) {
        final supplied = baseURI.isEmpty
            ? null
            : SourceURLResolver.resolve(baseURI);
        final resolved = SourceURLResolver.resolve(baseHref, baseURL: supplied);
        if (resolved != null) {
          effectiveBase = resolved.toString();
        }
      }
    }
    return _register(doc, effectiveBase);
  }

  @override
  List<int> select(int handle, String cssQuery) {
    final stored = _lookup(handle);
    final node = stored.node;
    final List<Element> matched;
    try {
      if (node is Document) {
        matched = node.querySelectorAll(cssQuery);
      } else if (node is Element) {
        matched = node.querySelectorAll(cssQuery);
      } else {
        matched = const [];
      }
    } on FormatException catch (error) {
      throw FormatException(
        "Invalid CSS selector '$cssQuery': ${error.message}",
      );
    } on UnimplementedError catch (error) {
      throw FormatException(
        "Invalid CSS selector '$cssQuery': ${error.message}",
      );
    }
    return [for (final el in matched) _register(el, stored.baseURI)];
  }

  @override
  int? selectFirst(int handle, String cssQuery) {
    final stored = _lookup(handle);
    final node = stored.node;
    final Element? matched;
    try {
      if (node is Document) {
        matched = node.querySelector(cssQuery);
      } else if (node is Element) {
        matched = node.querySelector(cssQuery);
      } else {
        matched = null;
      }
    } on FormatException catch (error) {
      throw FormatException(
        "Invalid CSS selector '$cssQuery': ${error.message}",
      );
    } on UnimplementedError catch (error) {
      throw FormatException(
        "Invalid CSS selector '$cssQuery': ${error.message}",
      );
    }
    return matched == null ? null : _register(matched, stored.baseURI);
  }

  @override
  String text(int handle, {required bool ownOnly}) {
    final node = _lookup(handle).node;
    final buffer = StringBuffer();
    if (ownOnly) {
      for (final child in node.nodes) {
        if (child is Text) {
          buffer.write(child.data);
        } else if (child is Element && child.localName == 'br') {
          buffer.write(' ');
        }
      }
    } else {
      _collectText(node, buffer);
    }
    return buffer.toString().replaceAll(_whitespacePattern, ' ').trim();
  }

  void _collectText(Node node, StringBuffer buffer) {
    for (final child in node.nodes) {
      if (child is Text) {
        buffer.write(child.data);
      } else if (child is Element) {
        if (child.localName == 'br') {
          buffer.write(' ');
        } else {
          _collectText(child, buffer);
        }
      }
    }
  }

  @override
  String innerHTML(int handle) {
    final node = _lookup(handle).node;
    if (node is Element) return node.innerHtml;
    if (node is Document) {
      final buffer = StringBuffer();
      for (final child in node.nodes) {
        if (child is Element) {
          buffer.write(child.outerHtml);
        } else if (child is Text) {
          buffer.write(child.data);
        }
      }
      return buffer.toString();
    }
    return '';
  }

  @override
  String outerHTML(int handle) {
    final node = _lookup(handle).node;
    if (node is Element) return node.outerHtml;
    if (node is Document) return node.outerHtml;
    return '';
  }

  @override
  String data(int handle) {
    final node = _lookup(handle).node;
    final buffer = StringBuffer();
    _collectData(node, buffer);
    return buffer.toString();
  }

  void _collectData(Node node, StringBuffer buffer) {
    for (final child in node.nodes) {
      if (child is Comment) {
        buffer.write(child.data ?? '');
      } else if (child is Element) {
        if (child.localName == 'script' || child.localName == 'style') {
          buffer.write(child.text);
        } else {
          _collectData(child, buffer);
        }
      }
    }
  }

  @override
  String attribute(int handle, String key) {
    final stored = _lookup(handle);
    final lower = key.toLowerCase();
    if (lower.startsWith('abs:')) {
      return absoluteURL(handle, key.substring(4));
    }
    final node = stored.node;
    if (node is Element) {
      return node.attributes[lower] ?? '';
    }
    return '';
  }

  @override
  bool hasAttribute(int handle, String key) {
    final stored = _lookup(handle);
    final lower = key.toLowerCase();
    if (lower.startsWith('abs:')) {
      return absoluteURL(handle, key.substring(4)).isNotEmpty;
    }
    final node = stored.node;
    if (node is Element) {
      return node.attributes.containsKey(lower);
    }
    return false;
  }

  @override
  String absoluteURL(int handle, String attributeKey) {
    final stored = _lookup(handle);
    final node = stored.node;
    if (node is! Element) return '';
    final rawAttr = node.attributes[attributeKey.toLowerCase()];
    if (rawAttr == null || rawAttr.isEmpty) return '';
    final baseURL = stored.baseURI.isEmpty
        ? null
        : SourceURLResolver.resolve(stored.baseURI);
    return SourceURLResolver.resolve(rawAttr, baseURL: baseURL)?.toString() ??
        '';
  }

  @override
  String tagName(int handle) {
    final node = _lookup(handle).node;
    if (node is Document) return '#root';
    if (node is Element) return node.localName ?? '';
    return '';
  }

  @override
  String id(int handle) {
    final node = _lookup(handle).node;
    if (node is Element) return node.id;
    return '';
  }

  @override
  bool hasClass(int handle, String className) {
    final node = _lookup(handle).node;
    if (node is! Element) return false;
    final target = className.toLowerCase();
    return node.classes.any((c) => c.toLowerCase() == target);
  }

  @override
  int? parent(int handle) {
    final stored = _lookup(handle);
    final parentNode = stored.node.parentNode;
    if (parentNode == null) return null;
    if (parentNode is Document || parentNode is Element) {
      return _register(parentNode, stored.baseURI);
    }
    return null;
  }

  @override
  List<int> children(int handle) {
    final stored = _lookup(handle);
    return [
      for (final child in stored.node.children)
        _register(child, stored.baseURI),
    ];
  }

  @override
  int? nextSibling(int handle) {
    final stored = _lookup(handle);
    final node = stored.node;
    if (node is! Element) return null;
    final sibling = node.nextElementSibling;
    return sibling == null ? null : _register(sibling, stored.baseURI);
  }

  @override
  int? previousSibling(int handle) {
    final stored = _lookup(handle);
    final node = stored.node;
    if (node is! Element) return null;
    final sibling = node.previousElementSibling;
    return sibling == null ? null : _register(sibling, stored.baseURI);
  }
}
