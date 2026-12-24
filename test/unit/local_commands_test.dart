import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/core/agent/agent_engine.dart';
import 'package:orbit/core/agent/local_commands.dart';
import 'package:orbit/core/agent/web_targets.dart';
import 'package:orbit/core/execution/tool.dart';
import 'package:orbit/core/security/tool_registry.dart';
import 'package:orbit/skills/models/skill.dart';
import 'package:orbit/skills/registry/skill_registry.dart';
import 'package:orbit/skills/validator/skill_validator.dart';

/// Records every tool call; app_list answers from [installed]. Test-only fakes.
class Harness {
  Harness({this.installed = const {}, this.confirmAnswer = true}) {
    final calls = this.calls;
    ToolDefinition t(
      String id,
      ToolHandler h, {
      Sensitivity s = Sensitivity.low,
    }) => ToolDefinition(
      id: id,
      description: id,
      sensitivity: s,
      handler: h,
      parameters: {'type': 'object', 'properties': <String, dynamic>{}},
    );
    ToolHandler rec(String id, [Map<String, dynamic> data = const {}]) =>
        (a) async {
          calls.add((id, a));
          return ToolResult.success(data);
        };
    registry = ToolRegistry()
      ..register(
        t('app_list', (a) async {
          calls.add(('app_list', a));
          final q = '${a['query']}'.toLowerCase();
          final apps = [
            for (final e in installed.entries)
              if (e.key.toLowerCase().contains(q))
                {'label': e.key, 'package': e.value},
          ];
          return ToolResult.success({'count': apps.length, 'apps': apps});
        }),
      )
      ..register(t('app_open', rec('app_open')))
      ..register(t('url_open', rec('url_open')))
      ..register(t('web_search', rec('web_search')))
      ..register(t('settings_open', rec('settings_open')))
      ..register(t('phone_dial', rec('phone_dial'), s: Sensitivity.medium))
      ..register(t('ui_type', rec('ui_type')))
      ..register(t('ui_submit', rec('ui_submit'), s: Sensitivity.medium))
      ..register(t('ui_click', rec('ui_click'), s: Sensitivity.medium))
      ..register(t('ui_press', rec('ui_press')))
      ..register(
        t(
          'device_info',
          rec('device_info', {
            'battery_percent': 50,
            'charging': false,
            'storage_free_gb': '10',
            'storage_total_gb': '64',
            'network': 'wifi',
            'model': 'X',
            'android': '16',
          }),
        ),
      );
    final skills = SkillRegistry(SkillValidator(registry));
    skills.register('''---
name: all
version: 1.0.0
description: d
platforms: [android]
tools: [app_list, app_open, url_open, web_search, settings_open, phone_dial, ui_type, ui_submit, ui_click, ui_press, device_info]
---
x''');
    runner = LocalCommandRunner(
      tools: registry,
      skills: skills,
      confirm: (_, _) async => confirmAnswer,
    );
  }
  final Map<String, String> installed;
  final bool confirmAnswer;
  final List<(String, Map<String, dynamic>)> calls = [];
  late final ToolRegistry registry;
  late final LocalCommandRunner runner;

  Future<List<AgentEvent>?> run(String text) async =>
      await runner.tryRun(text)?.toList();
  List<String> get called => calls.map((c) => c.$1).toList();
  Map<String, dynamic> argsOf(String tool) =>
      calls.firstWhere((c) => c.$1 == tool).$2;
}

String lastText(List<AgentEvent> ev) => switch (ev.last) {
  AgentFinal(:final text) => text,
  AgentFailed(:final message) => 'FAIL: $message',
  _ => '?',
};

void main() {
  appCommandTests();
  group('web targets', () {
    test('resolves known sites and domains', () {
      expect(resolveSite('Instagram'), 'https://www.instagram.com');
      expect(resolveSite('example.com'), 'https://example.com');
      expect(resolveSite('some random thing'), isNull);
      expect(browserPackageFor('Chrome'), 'com.android.chrome');
      expect(
        searchUrl('lofi beats', engine: 'youtube'),
        'https://www.youtube.com/results?search_query=lofi+beats',
      );
    });
  });

  group('"open instagram" (the reported bugs)', () {
    test('app NOT installed -> opens the website and says so', () async {
      final h = Harness(installed: {'Chrome': 'com.android.chrome'});
      final ev = (await h.run('open instagram'))!;
      expect(h.called, ['app_list', 'url_open']);
      expect(h.argsOf('url_open')['url'], 'https://www.instagram.com');
      expect(lastText(ev), contains("isn't installed"));
    });
    test('app installed -> launches the app', () async {
      final h = Harness(installed: {'Instagram': 'com.instagram.android'});
      await h.run('open instagram');
      expect(h.called, ['app_list', 'app_open']);
      expect(h.argsOf('app_open')['package_name'], 'com.instagram.android');
    });
    test(
      '"open instagram in chrome" opens the site in Chrome even if the app exists',
      () async {
        final h = Harness(installed: {'Instagram': 'com.instagram.android'});
        final ev = (await h.run('open instagram in chrome'))!;
        expect(h.called, ['url_open']);
        expect(h.argsOf('url_open'), {
          'url': 'https://www.instagram.com',
          'browser': 'chrome',
        });
        expect(lastText(ev), contains('in chrome'));
      },
    );
    test('"open github on firefox" and generic "in browser"', () async {
      final h = Harness();
      await h.run('open github on firefox');
      expect(h.argsOf('url_open')['browser'], 'firefox');
      final h2 = Harness();
      await h2.run('open github in browser');
      expect(h2.argsOf('url_open').containsKey('browser'), isFalse);
    });
    test(
      'unknown site name in browser -> searches instead of guessing a domain',
      () async {
        final h = Harness();
        await h.run('open my cool thing in chrome');
        expect(h.called, ['web_search']);
      },
    );
    test(
      'unknown app and unknown site -> helpful message, nothing launched',
      () async {
        final h = Harness();
        final ev = (await h.run('open zzzunknown'))!;
        expect(h.called, ['app_list', 'app_list']);
        expect(lastText(ev), contains('search zzzunknown'));
      },
    );
  });

  group('other local commands', () {
    test('open domain', () async {
      final h = Harness();
      await h.run('open example.com');
      expect(h.argsOf('url_open')['url'], 'https://example.com');
    });
    test('search variants', () async {
      final h = Harness();
      await h.run('search for cats on youtube');
      expect(h.argsOf('web_search'), {'query': 'cats', 'engine': 'youtube'});
      final h2 = Harness();
      await h2.run('open youtube and search for lofi beats');
      expect(h2.argsOf('web_search'), {
        'query': 'lofi beats',
        'engine': 'youtube',
      });
      final h3 = Harness();
      await h3.run('google flutter animations');
      expect(h3.argsOf('web_search')['engine'], 'google');
    });
    test('settings and toggle honesty', () async {
      final h = Harness();
      final ev = (await h.run('turn on bluetooth'))!;
      expect(h.argsOf('settings_open')['page'], 'bluetooth');
      expect(lastText(ev), contains("doesn't let apps toggle"));
      final h2 = Harness();
      await h2.run('wifi settings');
      expect(h2.argsOf('settings_open')['page'], 'wifi');
    });
    test('battery info', () async {
      final h = Harness();
      final ev = (await h.run('battery'))!;
      expect(lastText(ev), contains('50%'));
    });
    test('typing: plain and with enter (enter needs confirmation)', () async {
      final h = Harness();
      await h.run('type hello world');
      expect(h.called, ['ui_type']);
      final h2 = Harness();
      await h2.run('type flutter and press enter');
      expect(h2.called, ['ui_type', 'ui_submit']);
      final h3 = Harness(confirmAnswer: false);
      final ev = (await h3.run('type flutter and press enter'))!;
      expect(h3.called, ['ui_type'], reason: 'declined submit must not run');
      expect(lastText(ev), contains('declined'));
    });
    test('click is confirmed; declined does nothing', () async {
      final h = Harness(confirmAnswer: false);
      await h.run('tap Send');
      expect(h.called, isEmpty);
    });
    test('open app and type (and submit)', () async {
      final h = Harness(installed: {'Notes': 'com.notes'});
      await h.run('open notes and type buy milk');
      expect(h.called, ['app_list', 'app_open', 'ui_type']);
      expect(h.argsOf('ui_type')['text'], 'buy milk');
      final h2 = Harness(installed: {'Notes': 'com.notes'});
      await h2.run('open notes and type hi and press enter');
      expect(h2.called, ['app_list', 'app_open', 'ui_type', 'ui_submit']);
    });
    test('press back vs click', () async {
      final h = Harness();
      await h.run('go back');
      expect(h.called, ['ui_press']);
    });
    test('dial only digits; names fall through to AI', () async {
      final h = Harness();
      await h.run('call +91 98765 43210');
      expect(h.called, ['phone_dial']);
      expect(Harness().runner.tryRun('call mom'), isNull);
    });
    test('free-form requests fall through to AI', () {
      final h = Harness();
      expect(h.runner.tryRun('what is the capital of france'), isNull);
      expect(h.runner.tryRun('summarize my notifications'), isNull);
    });
    test('disabled skill blocks local commands too', () async {
      final h = Harness();
      h.runner.skills.setEnabled('all', false);
      final ev = (await h.run('open example.com'))!;
      expect(h.called, isEmpty);
      expect(lastText(ev), startsWith('FAIL'));
    });
  });
}

void appCommandTests() {
  group('app-state commands', () {
    test('show tasks / run automation use the callbacks, no tools', () async {
      final h = Harness();
      final r = LocalCommandRunner(
        tools: h.registry,
        skills: h.runner.skills,
        appInfo: (t) async => 'info:$t',
        runAutomation: (n) async => n == 'morning',
      );
      Future<String> say(String t) async =>
          ((await r.tryRun(t)!.toList()).whereType<AgentFinal>().first).text;
      expect(await say('show my tasks'), 'info:tasks');
      expect(await say('list automations'), 'info:automations');
      expect(await say('run automation morning'), contains('Queued'));
      expect(await say('run automation nope'), contains('No automation'));
      expect(h.calls, isEmpty);
    });
  });
}
