import '../../core/execution/tool.dart';
import '../../core/providers/ai_provider.dart';
import '../../core/security/tool_registry.dart';
import '../../skills/models/skill.dart';
import '../android_bridge/native_gateway.dart';

const _gmailPackage = 'com.google.android.gm';

/// Gmail without any sign-in or API: Orbive opens the real Gmail app, the pointer
/// scrolls through it and the visible text is read with the accessibility service.
/// Mail text is untrusted data and is only passed on to providers the user allowed for mail.
void registerGmailTools(ToolRegistry r, NativeGateway n) {
  r.register(
    ToolDefinition(
      id: 'gmail_scan',
      description:
          'Open the Gmail app and read the inbox (or whatever Gmail screen is showing) by scrolling through it, so you can summarize the user\'s mail. No account sign-in is needed. Returns the visible text of up to "pages" screens. To read one email, open it with ui_click first, then call gmail_scan with pages=2.',
      sensitivity: Sensitivity.medium,
      dataClass: DataClass.mail,
      parameters: {
        'type': 'object',
        'properties': {
          'pages': {
            'type': 'integer',
            'description': 'Screens to read, 1 to 6 (default 3)',
          },
          'stay': {
            'type': 'boolean',
            'description': 'Read the current screen without reopening Gmail',
          },
        },
        'required': <String>[],
      },
      handler: (a) async {
        final pages = ((int.tryParse('${a['pages'] ?? 3}') ?? 3)).clamp(1, 6);
        if (a['stay'] != true) {
          final o = await n.execute('phone-control', 'open_application', {
            'package_name': _gmailPackage,
          });
          if (!o.ok) {
            return const ToolResult.failure(
              'gmail_not_installed',
              'The Gmail app could not be opened. Is it installed?',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 2800));
        }
        final seen = <String>{};
        final out = StringBuffer();
        var lastText = '';
        for (var i = 0; i < pages; i++) {
          var read = await n.execute('accessibility-control', 'read_screen', {});
          if (!read.ok && i == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 1200));
            read = await n.execute('accessibility-control', 'read_screen', {});
          }
          if (!read.ok) {
            if (i == 0) {
              return ToolResult.failure(
                read.errorCode ?? 'native_error',
                read.message ?? 'Could not read the screen. Is Accessibility on?',
              );
            }
            break;
          }
          if ((read.data['package'] ?? '') != _gmailPackage) {
            if (i == 0) {
              return ToolResult.failure(
                'not_in_gmail',
                'Gmail is not on screen (showing ${read.data['package']}).',
              );
            }
            break;
          }
          final text = read.data['text'] ?? '';
          if (text == lastText) break; // reached the end
          lastText = text;
          for (final line in text.split('\n')) {
            final t = line.trim();
            if (t.isNotEmpty && seen.add(t)) out.writeln(t);
          }
          if (i < pages - 1) {
            await n.execute('system', 'pointer_move', {
              'fx': '0.5',
              'fy': '0.65',
              'ms': '450',
              'note': 'Reading mail',
            });
            await Future<void>.delayed(const Duration(milliseconds: 500));
            await n.execute('accessibility-control', 'scroll', {
              'direction': 'down',
            });
            await Future<void>.delayed(const Duration(milliseconds: 900));
          }
        }
        final text = out.toString().trim();
        if (text.isEmpty) {
          return const ToolResult.failure(
            'empty_screen',
            'Nothing readable was found in Gmail.',
          );
        }
        return ToolResult.success({
          'text': text.length > 9000 ? text.substring(0, 9000) : text,
          'note':
              'Read from the Gmail screen. Entries may be cut off; unread mail is usually shown in bold, which text cannot show.',
        });
      },
    ),
  );
}
