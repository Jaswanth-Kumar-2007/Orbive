/// A parsed SKILL.md. Pure data: a skill can describe tools but never
/// contains code, and listing a permission here never grants it.
enum Sensitivity { low, medium, high }

class Skill {
  const Skill({
    required this.name,
    required this.version,
    required this.author,
    required this.description,
    required this.platforms,
    required this.permissions,
    required this.tools,
    required this.requires,
    required this.sensitivity,
    required this.instructions,
    String? id,
    this.category = 'general',
    this.minAndroid,
    this.optionalPermissions = const [],
  }) : id = id ?? 'android.$name';

  final String name;

  /// Stable identifier, e.g. `android.phone-control`.
  final String id;
  final String category;

  /// Lowest Android API level this skill supports (null = any).
  final int? minAndroid;
  final List<String> optionalPermissions;
  final String version;
  final String author;
  final String description;
  final List<String> platforms;

  /// Informational only. Real grants come exclusively from Android dialogs.
  final List<String> permissions;

  /// IDs that must exist in the ToolRegistry.
  final List<String> tools;
  final List<String> requires;
  final Sensitivity sensitivity;
  final String instructions;
}

class SkillParseException implements Exception {
  SkillParseException(this.message);
  final String message;
  @override
  String toString() => 'SkillParseException: $message';
}
