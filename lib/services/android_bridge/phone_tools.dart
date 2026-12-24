import 'dart:convert';

import '../../core/execution/tool.dart';
import '../../core/security/tool_registry.dart';
import 'native_gateway.dart';

/// Registers the phone-control tools. Each is a thin, validated mapping onto
/// one allowlisted native action.
void registerPhoneTools(ToolRegistry registry, NativeGateway native) {
  registry.register(
    ToolDefinition(
      id: 'app_list',
      description:
          'List launchable apps installed on the phone, optionally filtered by name. Returns label and package name.',
      parameters: {
        'type': 'object',
        'properties': {
          'query': {
            'type': 'string',
            'description': 'Part of the app name, e.g. "whatsapp".',
          },
          'limit': {'type': 'integer', 'description': 'How many to return (default 25, up to 500).'},
        },
      },
      handler: (args) async {
        final r = await native.execute('phone-control', 'list_applications', {
          'query': (args['query'] ?? '').toString(),
          'limit': '${((int.tryParse('${args['limit'] ?? ''}') ?? 25).clamp(1, 500))}',
        });
        if (!r.ok)
          return ToolResult.failure(
            r.errorCode ?? 'native_error',
            r.message ?? 'failed',
          );
        return ToolResult.success({
          'count': int.tryParse(r.data['count'] ?? '') ?? 0,
          'apps': jsonDecode(r.data['apps'] ?? '[]'),
        });
      },
    ),
  );

  registry.register(
    ToolDefinition(
      id: 'app_open',
      description: 'Open an installed app by its exact package name.',
      parameters: {
        'type': 'object',
        'properties': {
          'package_name': {
            'type': 'string',
            'description': 'Exact package name from app_list.',
          },
        },
        'required': ['package_name'],
      },
      handler: (args) async {
        final r = await native.execute('phone-control', 'open_application', {
          'package_name': (args['package_name'] ?? '').toString(),
        });
        if (!r.ok)
          return ToolResult.failure(
            r.errorCode ?? 'native_error',
            r.message ?? 'failed',
          );
        return ToolResult.success({
          'opened': r.data['label'],
          'package': r.data['package'],
        });
      },
    ),
  );
}
