import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app_providers.dart';

const tourDoneKey = 'tour_done';

class _Step {
  const _Step(this.icon, this.title, this.body, this.say);
  final IconData icon;
  final String title, body;
  final List<String> say;
}

const _steps = <_Step>[
  _Step(Icons.near_me_outlined, 'The cursor is Orbive',
      'Turn on Cursor mode in Settings. An arrow appears on your screen and listens all the time. What you say shows beside it, and it glides to what it is about to touch. A green tick means done; an orange ! means it could not.',
      ['Settings > Cursor mode > on', 'Turn Accessibility on once when asked']),
  _Step(Icons.open_with, 'Moving the cursor by voice',
      'Say a direction to nudge it, add "a little" or "a lot" to change the step, or send it to a spot. Then say click.',
      ['"Move cursor right"  /  "left a little"  /  "up a lot"', '"Cursor to the top left"  /  "center"  /  "bottom"', '"Click"  /  "long press"  /  "double tap"']),
  _Step(Icons.apps, 'Opening and switching apps',
      'Orbive goes the way you would: home screen, the folder, then the app. It knows your phone\'s size, keyboard and navigation style after the first use.',
      ['"Open YouTube"  /  "Open WhatsApp"  /  "Open Orbive"', '"Open last app"  /  "Recent apps"', '"Remove YouTube from recents"  /  "Clear all apps"']),
  _Step(Icons.search, 'Searching inside apps',
      'Say the app and what to look for. Orbive finds that app\'s own search, types, and shows results. It never buys, pays, posts or sends without asking you on the phone.',
      ['"Search lo-fi on Spotify"  /  "Search shoes on Amazon"', '"Search biryani on Swiggy"  /  "Open cart in Zomato"', '"Search contact Ravi"  /  "Open keypad in Phone"']),
  _Step(Icons.mic_none, 'Pause, sleep and stop',
      'You are always in control, by voice or from the notification buttons.',
      ['"Pause"  then  "Resume"', '"Sleep"  (stop listening)  and  "Wake up"', '"Stop"  (cancel what it is doing)', '"Clear"  (forget the words it just heard, then say it again)']),
  _Step(Icons.support_agent_outlined, 'AI call assistant',
      'In Settings > AI call assistant, list the numbers you want answered, the language for each (English, Telugu or Hindi), what the call is about, and how many calls in how many minutes. It tells the caller it is an AI, talks in that language, and leaves you a written summary. Nothing is recorded.',
      ['Allow "call" data for your AI provider first']),
];

class TourScreen extends ConsumerStatefulWidget {
  const TourScreen({super.key});
  @override
  ConsumerState<TourScreen> createState() => _TourState();
}

class _TourState extends ConsumerState<TourScreen> {
  final _c = PageController();
  int _i = 0;

  Future<void> _done() async {
    await ref.read(secureStoreProvider).write(tourDoneKey, '1');
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final last = _i == _steps.length - 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('How to use Orbive'),
        actions: [TextButton(onPressed: _done, child: const Text('Skip'))],
      ),
      body: Column(children: [
        Expanded(
          child: PageView.builder(
            controller: _c,
            itemCount: _steps.length,
            onPageChanged: (v) => setState(() => _i = v),
            itemBuilder: (_, i) {
              final s = _steps[i];
              return ListView(padding: const EdgeInsets.all(24), children: [
                const SizedBox(height: 12),
                Center(child: Container(
                  width: 96, height: 96,
                  decoration: BoxDecoration(color: Colors.black, shape: BoxShape.circle, border: Border.all(color: cs.outline, width: 2)),
                  child: Icon(s.icon, size: 44, color: Colors.white),
                )),
                const SizedBox(height: 24),
                Text(s.title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 12),
                Text(s.body, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, height: 1.4)),
                const SizedBox(height: 20),
                for (final line in s.say)
                  Card(child: Padding(padding: const EdgeInsets.all(12), child: Text(line))),
              ]);
            },
          ),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < _steps.length; i++)
            Container(margin: const EdgeInsets.all(4), width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: i == _i ? cs.primary : cs.outlineVariant)),
        ]),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(width: double.infinity, child: FilledButton(
            onPressed: last ? _done : () => _c.nextPage(duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
            child: Text(last ? 'Start' : 'Next'),
          )),
        ),
      ]),
    );
  }
}
