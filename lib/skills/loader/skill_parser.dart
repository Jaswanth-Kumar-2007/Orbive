import 'package:yaml/yaml.dart';

import '../models/skill.dart';

/// Parses YAML-frontmatter + Markdown into a [Skill]. Parsing only; policy
/// checks live in SkillValidator.
class SkillParser {
  const SkillParser();

  /// [manifestYaml] (manifest.yaml) overrides/extends the frontmatter fields:
  /// id, category, min_android, author, permissions, optional_permissions, tools, requires.
  Skill parse(String source, {String? manifestYaml}) {
    final text = source.replaceAll('\r\n', '\n');
    if (!text.startsWith('---\n')) {
      throw SkillParseException(
        'Missing YAML frontmatter (file must start with ---).',
      );
    }
    final end = text.indexOf('\n---', 4);
    if (end == -1) {
      throw SkillParseException('Unterminated YAML frontmatter.');
    }
    final yamlText = text.substring(4, end);
    final body = text.substring(end + 4).trim();

    final dynamic doc;
    try {
      doc = loadYaml(yamlText);
    } on YamlException catch (e) {
      throw SkillParseException('Invalid YAML: ${e.message}');
    }
    if (doc is! YamlMap) {
      throw SkillParseException('Frontmatter must be a YAML mapping.');
    }

    final YamlMap manifest;
    if (manifestYaml == null || manifestYaml.trim().isEmpty) {
      manifest = YamlMap();
    } else {
      final Object? m;
      try {
        m = loadYaml(manifestYaml);
      } on YamlException catch (e) {
        throw SkillParseException('Invalid manifest.yaml: ${e.message}');
      }
      if (m is! YamlMap) {
        throw SkillParseException('manifest.yaml must be a YAML mapping.');
      }
      manifest = m;
    }
    dynamic field(String k) => manifest.containsKey(k) ? manifest[k] : doc[k];

    String req(String k) {
      final v = field(k);
      if (v == null || v.toString().trim().isEmpty) {
        throw SkillParseException('Missing required field "$k".');
      }
      return v.toString().trim();
    }

    List<String> list(String k) {
      final v = field(k);
      if (v == null) return const [];
      if (v is! YamlList)
        throw SkillParseException('Field "$k" must be a list.');
      return v.map((e) => e.toString()).toList(growable: false);
    }

    final sens = (doc['sensitivity'] ?? 'low').toString();
    final sensitivity = Sensitivity.values.where((s) => s.name == sens);
    if (sensitivity.isEmpty) {
      throw SkillParseException('sensitivity must be low, medium or high.');
    }

    return Skill(
      name: req('name'),
      version: req('version'),
      author: (field('author') ?? 'unknown').toString(),
      id: field('id')?.toString(),
      category: (field('category') ?? 'general').toString(),
      minAndroid: int.tryParse('${field('min_android') ?? ''}'),
      optionalPermissions: list('optional_permissions'),
      description: req('description'),
      platforms: list('platforms'),
      permissions: list('permissions'),
      tools: list('tools'),
      requires: list('requires'),
      sensitivity: sensitivity.first,
      instructions: body,
    );
  }
}
