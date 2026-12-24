import 'dart:io';

import 'loader/skill_parser.dart';
import 'models/skill.dart' show SkillParseException;
import 'registry/skill_registry.dart';
import 'validator/skill_validator.dart';

/// Result of checking a skill package before anything is installed.
class SkillPreview {
  SkillPreview({
    this.error,
    this.skill,
    this.issues = const [],
    this.existingVersion,
    this.isUpdate = false,
  });
  final String? error; // parse problem
  final dynamic skill; // Skill
  final List<SkillIssue> issues;
  final String? existingVersion;
  final bool isUpdate;
  bool get installable =>
      error == null && skill != null && !issues.any((i) => i.fatal);
}

/// User-installed skills live in `<root>/<name>/SKILL.md` (+ optional
/// manifest.yaml). The previous version is kept as SKILL.prev.md so an update
/// can be rolled back. Skills are DATA: installing one never runs code, and
/// built-in skills can never be replaced.
class SkillPackages {
  SkillPackages(this.root, this._validator, {Set<String> builtIn = const {}})
    : _builtIn = builtIn;
  final Directory root;
  final SkillValidator _validator;
  final Set<String> _builtIn;

  Directory _dir(String name) =>
      Directory('${root.path}${Platform.pathSeparator}$name');
  File _f(String name, String file) =>
      File('${_dir(name).path}${Platform.pathSeparator}$file');

  SkillPreview preview(
    String markdown, {
    String? manifestYaml,
    Set<String> known = const {},
  }) {
    try {
      final skill = const SkillParser().parse(
        markdown,
        manifestYaml: manifestYaml,
      );
      final issues = _validator.validate(skill, knownSkills: known);
      if (_builtIn.contains(skill.name)) {
        issues.add(
          const SkillIssue(
            'a built-in skill already uses this name; built-ins cannot be replaced.',
          ),
        );
      }
      String? existing;
      final f = _f(skill.name, 'SKILL.md');
      if (f.existsSync()) {
        try {
          existing = const SkillParser().parse(f.readAsStringSync()).version;
        } catch (_) {}
      }
      if (existing != null && _cmp(skill.version, existing) <= 0) {
        issues.add(
          SkillIssue(
            'version ${skill.version} is not newer than the installed $existing.',
            fatal: false,
          ),
        );
      }
      return SkillPreview(
        skill: skill,
        issues: issues,
        existingVersion: existing,
        isUpdate: existing != null,
      );
    } on SkillParseException catch (e) {
      return SkillPreview(error: e.message);
    }
  }

  /// Writes the package. Returns null on success, or a reason.
  String? install(
    String markdown, {
    String? manifestYaml,
    Set<String> known = const {},
  }) {
    final p = preview(markdown, manifestYaml: manifestYaml, known: known);
    if (!p.installable)
      return p.error ??
          p.issues.where((i) => i.fatal).map((i) => i.message).join('; ');
    final name = p.skill.name as String;
    _dir(name).createSync(recursive: true);
    final cur = _f(name, 'SKILL.md');
    if (cur.existsSync()) {
      cur.copySync(_f(name, 'SKILL.prev.md').path);
      final m = _f(name, 'manifest.yaml');
      if (m.existsSync()) m.copySync(_f(name, 'manifest.prev.yaml').path);
    }
    cur.writeAsStringSync(markdown, flush: true);
    final mf = _f(name, 'manifest.yaml');
    if (manifestYaml != null && manifestYaml.trim().isNotEmpty) {
      mf.writeAsStringSync(manifestYaml, flush: true);
    } else if (mf.existsSync()) {
      mf.deleteSync();
    }
    return null;
  }

  bool hasPrevious(String name) => _f(name, 'SKILL.prev.md').existsSync();

  /// Swap the current and previous versions.
  bool rollback(String name) {
    final prev = _f(name, 'SKILL.prev.md');
    if (!prev.existsSync()) return false;
    final cur = _f(name, 'SKILL.md');
    final tmp = cur.readAsStringSync();
    cur.writeAsStringSync(prev.readAsStringSync(), flush: true);
    prev.writeAsStringSync(tmp, flush: true);
    final pm = _f(name, 'manifest.prev.yaml');
    final cm = _f(name, 'manifest.yaml');
    final curM = cm.existsSync() ? cm.readAsStringSync() : null;
    if (pm.existsSync()) {
      cm.writeAsStringSync(pm.readAsStringSync(), flush: true);
    } else if (cm.existsSync()) {
      cm.deleteSync();
    }
    if (curM != null) pm.writeAsStringSync(curM, flush: true);
    return true;
  }

  void uninstall(String name) {
    if (_builtIn.contains(name)) return;
    final d = _dir(name);
    if (d.existsSync()) d.deleteSync(recursive: true);
  }

  /// (markdown, manifest) of every installed user skill.
  List<(String, String?)> loadAll() {
    if (!root.existsSync()) return [];
    final out = <(String, String?)>[];
    for (final d in root.listSync().whereType<Directory>()) {
      final md = File('${d.path}${Platform.pathSeparator}SKILL.md');
      if (!md.existsSync()) continue;
      final mf = File('${d.path}${Platform.pathSeparator}manifest.yaml');
      out.add((
        md.readAsStringSync(),
        mf.existsSync() ? mf.readAsStringSync() : null,
      ));
    }
    return out;
  }

  static int _cmp(String a, String b) {
    final x = a.split('.').map(int.tryParse).toList();
    final y = b.split('.').map(int.tryParse).toList();
    for (var i = 0; i < 3; i++) {
      final d = (x.elementAtOrNull(i) ?? 0) - (y.elementAtOrNull(i) ?? 0);
      if (d != 0) return d;
    }
    return 0;
  }
}

/// Registry helper: load every user skill (disabled until approved).
void registerUserSkills(
  SkillRegistry registry,
  SkillPackages pkgs,
  Set<String> enabledNames,
) {
  for (final (md, mf) in pkgs.loadAll()) {
    try {
      final name = const SkillParser().parse(md, manifestYaml: mf).name;
      registry.register(
        md,
        builtIn: false,
        manifestYaml: mf,
        enabled: enabledNames.contains(name),
      );
    } catch (_) {
      // A corrupt package is skipped, never fatal.
    }
  }
}
