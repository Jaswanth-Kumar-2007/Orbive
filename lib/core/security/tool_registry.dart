import '../execution/tool.dart';

/// The allowlist. Only tools registered here can ever execute.
class ToolRegistry {
  final Map<String, ToolDefinition> _tools = {};

  void register(ToolDefinition tool) {
    if (_tools.containsKey(tool.id)) {
      throw StateError('Tool already registered: ${tool.id}');
    }
    _tools[tool.id] = tool;
  }

  ToolDefinition? lookup(String id) => _tools[id];
  bool contains(String id) => _tools.containsKey(id);
  Iterable<String> get ids => _tools.keys;
}
