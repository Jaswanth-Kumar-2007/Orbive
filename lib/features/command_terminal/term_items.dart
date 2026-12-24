import '../../core/execution/tool.dart';

/// One row in the terminal. JSON round-trips so conversations can be saved.
sealed class TermItem {
  const TermItem();
  Map<String, dynamic> toJson();

  static TermItem fromJson(Map<String, dynamic> j) {
    switch (j['t']) {
      case 'user':
        return UserItem(j['text'] as String);
      case 'assistant':
        return AssistantItem(j['text'] as String, isError: j['error'] == true);
      default:
        final r = j['result'] as Map?;
        return ToolItem(
          j['tool'] as String,
          Map<String, dynamic>.from(j['args'] as Map? ?? {}),
          result: r == null
              ? null
              : (r['ok'] == true
                    ? ToolResult.success(
                        Map<String, dynamic>.from(r['data'] as Map? ?? {}),
                      )
                    : ToolResult.failure(
                        r['error'] as String?,
                        r['message'] as String?,
                      )),
        );
    }
  }
}

class UserItem extends TermItem {
  const UserItem(this.text);
  final String text;
  @override
  Map<String, dynamic> toJson() => {'t': 'user', 'text': text};
}

class AssistantItem extends TermItem {
  const AssistantItem(this.text, {this.isError = false});
  final String text;
  final bool isError;
  @override
  Map<String, dynamic> toJson() => {
    't': 'assistant',
    'text': text,
    'error': isError,
  };
}

class ToolItem extends TermItem {
  const ToolItem(this.tool, this.args, {this.result});
  final String tool;
  final Map<String, dynamic> args;
  final ToolResult? result;
  @override
  Map<String, dynamic> toJson() => {
    't': 'tool',
    'tool': tool,
    'args': args,
    if (result != null)
      'result': {
        'ok': result!.ok,
        'data': result!.data,
        'error': result!.errorCode,
        'message': result!.message,
      },
  };
}
