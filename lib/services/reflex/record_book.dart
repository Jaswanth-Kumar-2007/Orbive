import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// A small memory of what worked: "in WhatsApp, 'search' was the control called X at this spot".
/// Next time the exact label is missing (a different language, a redesign) the record still finds
/// it. It stores only app package, the spoken phrase, the control's label and its position, all on
/// this phone.
class RecordBook {
  RecordBook._();
  static final RecordBook instance = RecordBook._();

  Map<String, dynamic>? _data;
  File? _file;

  Future<void> _load() async {
    if (_data != null) return;
    _file = File('${(await getApplicationDocumentsDirectory()).path}${Platform.pathSeparator}reflex_record.json');
    try {
      _data = _file!.existsSync() ? jsonDecode(_file!.readAsStringSync()) as Map<String, dynamic> : {};
    } catch (_) {
      _data = {};
    }
  }

  static String _k(String phrase) => phrase.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), '').trim();

  Future<void> remember(String package, String phrase, String label, double fx, double fy) async {
    await _load();
    final app = (_data![package] ??= <String, dynamic>{}) as Map<String, dynamic>;
    final old = app[_k(phrase)] as Map<String, dynamic>?;
    app[_k(phrase)] = {'label': label, 'fx': fx, 'fy': fy, 'n': ((old?['n'] as int?) ?? 0) + 1};
    if (app.length > 200) app.remove(app.keys.first);
    try {
      _file!.writeAsStringSync(jsonEncode(_data));
    } catch (_) {}
  }

  /// (label, fx, fy, times) or null.
  Future<(String, double, double, int)?> recall(String package, String phrase) async {
    await _load();
    final e = (_data![package] as Map<String, dynamic>?)?[_k(phrase)] as Map<String, dynamic>?;
    if (e == null) return null;
    return (e['label'] as String, (e['fx'] as num).toDouble(), (e['fy'] as num).toDouble(), (e['n'] as int?) ?? 1);
  }
}
