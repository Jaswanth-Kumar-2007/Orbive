import '../loader/skill_parser.dart';
import '../models/skill.dart';
import '../validator/skill_validator.dart';

enum SkillStatus { functional, nonFunctional }

class InstalledSkill {
  InstalledSkill(
    this.skill,
    this.status,
    this.issues, {
    this.enabled = true,
    this.builtIn = true,
    this.markdown = '',
    this.manifest,
  });
  final bool builtIn;

  /// The exact source text (for preview/export).
  final String markdown;
  final String? manifest;
  final Skill skill;
  final SkillStatus status;
  final List<SkillIssue> issues;
  bool enabled;
}

/// Central registry: registration, validation, activation, removal.
class SkillRegistry {
  SkillRegistry(this._validator, [this._parser = const SkillParser()]);

  final SkillValidator _validator;
  final SkillParser _parser;
  final Map<String, InstalledSkill> _skills = {};

  List<InstalledSkill> get all => _skills.values.toList(growable: false);

  /// Registers a SKILL.md. Skills with fatal issues are kept but flagged
  /// non-functional and cannot be enabled.
  InstalledSkill register(
    String skillMarkdown, {
    bool enabled = true,
    bool builtIn = true,
    String? manifestYaml,
  }) {
    final skill = _parser.parse(skillMarkdown, manifestYaml: manifestYaml);
    final issues = _validator.validate(
      skill,
      knownSkills: _skills.keys.toSet(),
    );
    final fatal = issues.any((i) => i.fatal);
    final entry = InstalledSkill(
      skill,
      fatal ? SkillStatus.nonFunctional : SkillStatus.functional,
      issues,
      enabled: enabled && !fatal,
      builtIn: builtIn,
      markdown: skillMarkdown,
      manifest: manifestYaml,
    );
    _skills[skill.name] = entry;
    return entry;
  }

  bool setEnabled(String name, bool enabled) {
    final s = _skills[name];
    if (s == null || s.status != SkillStatus.functional) return false;
    s.enabled = enabled;
    return true;
  }

  void remove(String name) => _skills.remove(name);

  /// Tool ids exposed to the model: only from enabled, functional skills.
  Set<String> get activeToolIds => {
    for (final s in _skills.values)
      if (s.enabled && s.status == SkillStatus.functional) ...s.skill.tools,
  };

  /// Instructions of active skills, injected into the system prompt.
  String get activeInstructions => _skills.values
      .where((s) => s.enabled && s.status == SkillStatus.functional)
      .map(
        (s) =>
            '## Skill: ${s.skill.name}\n${s.skill.description}\n\n${s.skill.instructions}',
      )
      .join('\n\n');
}
