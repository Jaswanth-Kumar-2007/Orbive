import '../../core/security/tool_registry.dart';
import '../models/skill.dart';

class SkillIssue {
  const SkillIssue(this.message, {this.fatal = true});
  final String message;

  /// Fatal issues block installation; non-fatal ones are warnings.
  final bool fatal;
}

/// Static checks applied to every skill (built-in, imported or AI-proposed).
class SkillValidator {
  SkillValidator(this._tools);
  final ToolRegistry _tools;

  static final _name = RegExp(r'^[a-z][a-z0-9-]{1,40}$');
  static final _id = RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9-]*)+$');
  static final _semver = RegExp(r'^\d+\.\d+\.\d+$');
  static final _secret = RegExp(
    r'(AIza[0-9A-Za-z_\-]{20,}|sk-[A-Za-z0-9_\-]{20,}|sk-ant-[A-Za-z0-9_\-]{10,}|gsk_[A-Za-z0-9]{20,}|Bearer\s+[A-Za-z0-9._\-]{20,})',
  );
  static const maxInstructionChars = 20000;

  List<SkillIssue> validate(Skill s, {Set<String> knownSkills = const {}}) {
    final issues = <SkillIssue>[];
    if (!_name.hasMatch(s.name)) {
      issues.add(
        const SkillIssue('name must be lowercase letters, digits, hyphens.'),
      );
    }
    if (!_id.hasMatch(s.id)) {
      issues.add(const SkillIssue('id must look like android.my-skill.'));
    }
    if (!_semver.hasMatch(s.version)) {
      issues.add(const SkillIssue('version must look like 1.2.3.'));
    }
    if (!s.platforms.contains('android')) {
      issues.add(
        const SkillIssue('skill does not declare platform "android".'),
      );
    }
    if (s.instructions.length > maxInstructionChars) {
      issues.add(const SkillIssue('instructions exceed the size limit.'));
    }
    if (_secret.hasMatch(s.instructions) || _secret.hasMatch(s.description)) {
      issues.add(
        const SkillIssue('skill appears to contain an API key or token.'),
      );
    }
    for (final t in s.tools) {
      if (!_tools.contains(t)) {
        issues.add(
          SkillIssue(
            'references unregistered tool "$t" (skill would be non-functional).',
          ),
        );
      }
    }
    for (final d in s.requires) {
      if (!knownSkills.contains(d)) {
        issues.add(SkillIssue('depends on missing skill "$d".'));
      }
    }
    return issues;
  }
}
