import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/execution/tool.dart';
import 'package:orbit/core/security/tool_registry.dart';
import 'package:orbit/skills/registry/skill_registry.dart';
import 'package:orbit/skills/skill_packages.dart';
import 'package:orbit/skills/validator/skill_validator.dart';

String md(String name, String version, {String tools = '[app_open]'}) =>
    '''---
name: $name
version: $version
author: me
description: Test skill.
platforms: [android]
tools: $tools
requires: []
---
Be helpful.
''';

void main() {
  late Directory dir;
  late SkillPackages pk;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('orbit_skills');
    final reg = ToolRegistry()
      ..register(
        ToolDefinition(
          id: 'app_open',
          description: 'x',
          parameters: {'type': 'object', 'properties': <String, dynamic>{}},
          handler: (_) async => const ToolResult.success({}),
        ),
      );
    pk = SkillPackages(dir, SkillValidator(reg), builtIn: {'phone-control'});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('install, update keeps previous version, rollback swaps back', () {
    expect(pk.install(md('my-skill', '1.0.0')), isNull);
    expect(pk.hasPrevious('my-skill'), isFalse);
    expect(pk.install(md('my-skill', '1.1.0')), isNull);
    expect(pk.hasPrevious('my-skill'), isTrue);
    expect(pk.loadAll().single.$1, contains('1.1.0'));
    expect(pk.rollback('my-skill'), isTrue);
    expect(pk.loadAll().single.$1, contains('1.0.0'));
    pk.uninstall('my-skill');
    expect(pk.loadAll(), isEmpty);
  });

  test('skills with unknown tools or built-in names are refused', () {
    expect(
      pk.install(md('ghost', '1.0.0', tools: '[run_shell]')),
      contains('unregistered tool'),
    );
    expect(pk.install(md('phone-control', '9.0.0')), contains('built-in'));
    expect(pk.install('not a skill'), isNotNull);
    expect(pk.loadAll(), isEmpty);
  });

  test('manifest.yaml overrides id/category and ids are validated', () {
    final p = pk.preview(
      md('mine', '1.0.0'),
      manifestYaml: 'id: android.mine\ncategory: music\nmin_android: 30\n',
    );
    expect(p.skill.id, 'android.mine');
    expect(p.skill.category, 'music');
    expect(p.skill.minAndroid, 30);
    expect(
      pk.preview(md('mine', '1.0.0'), manifestYaml: 'id: Bad ID\n').installable,
      isFalse,
    );
  });

  test('user skills load disabled unless approved', () {
    pk.install(md('mine', '1.0.0'));
    final r = SkillRegistry(
      SkillValidator(
        ToolRegistry()..register(
          ToolDefinition(
            id: 'app_open',
            description: 'x',
            parameters: {'type': 'object', 'properties': <String, dynamic>{}},
            handler: (_) async => const ToolResult.success({}),
          ),
        ),
      ),
    );
    registerUserSkills(r, pk, {});
    expect(r.all.single.enabled, isFalse);
    expect(r.all.single.builtIn, isFalse);
    expect(r.activeToolIds, isEmpty);
  });
}
