// BgmSourceParser
// Per-execution HTML DOM handle table protocol exposed to JavaScript modules.

/// Per-execution HTML DOM handle table exposed to JavaScript scripts.
/// Keeping parsed DOM trees inside a short-lived handle table avoids passing
/// native node objects across the JS boundary and releases memory after each call.
abstract interface class SourceHTMLBridgeSession {
  int parseDocument({
    required String html,
    required String baseURI,
    required bool asFragment,
  });

  List<int> select(int handle, String cssQuery);
  int? selectFirst(int handle, String cssQuery);
  String text(int handle, {required bool ownOnly});
  String innerHTML(int handle);
  String outerHTML(int handle);
  String data(int handle);
  String attribute(int handle, String key);
  bool hasAttribute(int handle, String key);
  String absoluteURL(int handle, String attributeKey);
  String tagName(int handle);
  String id(int handle);
  bool hasClass(int handle, String className);
  int? parent(int handle);
  List<int> children(int handle);
  int? nextSibling(int handle);
  int? previousSibling(int handle);
}

/// Factory creating fresh [SourceHTMLBridgeSession] instances for each JS execution.
abstract interface class SourceHTMLBridgeFactory {
  SourceHTMLBridgeSession makeSession();
}
