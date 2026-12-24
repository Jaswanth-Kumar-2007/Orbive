import 'package:flutter_test/flutter_test.dart';
import 'package:orbit/services/web/research_tools.dart';

void main() {
  test('blocks private and non-http urls', () {
    for (final u in [
      'http://localhost/x',
      'http://127.0.0.1',
      'http://192.168.1.5/a',
      'http://10.0.0.2',
      'http://172.20.1.1',
      'file:///etc/passwd',
      'javascript:alert(1)',
      'http://169.254.169.254/',
      'http://printer.local/',
    ]) {
      expect(WebText.isPublicHttp(u), isFalse, reason: u);
    }
    expect(WebText.isPublicHttp('https://example.com/a?b=1'), isTrue);
    expect(WebText.isPublicHttp('http://172.32.0.1'), isTrue);
  });

  test(
    'parses duckduckgo results, unwraps links, drops ads and duplicates',
    () {
      const html = '''
<a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa&amp;rut=1">Example <b>A</b></a>
<a class="result__snippet" href="x">First &amp; best</a>
<a class="result__a" href="//duckduckgo.com/y.js?ad=1">Ad</a>
<a class="result__snippet" href="x">ad text</a>
<a class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.com%2Fa">Dup</a>
<a class="result__snippet" href="x">dup</a>
<a class="result__a" href="https://other.org/b">Other</a>
<a class="result__snippet" href="x">Second</a>
''';
      final r = WebText.parseDuckDuckGo(html);
      expect(r.map((e) => e['url']), [
        'https://example.com/a',
        'https://other.org/b',
      ]);
      expect(r.first['title'], 'Example A');
      expect(r.first['snippet'], 'First & best');
      expect(r.last['snippet'], 'Second');
    },
  );

  test('readable drops scripts and chrome', () {
    final p = WebText.readable(
      '<html><title>T &amp; U</title><nav>menu</nav><script>evil()</script><body><h1>Head</h1><p>Hello   world</p><footer>foot</footer></body></html>',
    );
    expect(p.title, 'T & U');
    expect(p.text, contains('Head'));
    expect(p.text, contains('Hello world'));
    expect(p.text, isNot(contains('evil')));
    expect(p.text, isNot(contains('menu')));
    expect(p.text, isNot(contains('foot')));
  });
}
