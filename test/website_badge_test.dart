import 'package:flutter_test/flutter_test.dart';
import 'package:utopia_app/widgets/social_badge.dart';

void main() {
  group('WebsiteBadge URL normalization', () {
    test('normalizes valid domains and full URLs', () {
      expect(WebsiteBadge.sanitizeUrl('john.dev'), 'https://john.dev');
      expect(WebsiteBadge.sanitizeUrl('  www.john.dev/  '), 'https://www.john.dev');
      expect(
        WebsiteBadge.sanitizeUrl('https://Example.COM/work?tab=1'),
        'https://example.com/work?tab=1',
      );
      expect(WebsiteBadge.sanitizeUrl('http://sub.site.io/'), 'http://sub.site.io');
    });

    test('rejects blank, malformed, and unsafe schemes', () {
      expect(WebsiteBadge.sanitizeUrl(''), '');
      expect(WebsiteBadge.sanitizeUrl('   '), '');
      expect(WebsiteBadge.sanitizeUrl('not a url'), '');
      expect(WebsiteBadge.sanitizeUrl('justword'), '');
      expect(WebsiteBadge.sanitizeUrl('https://'), '');
      expect(WebsiteBadge.sanitizeUrl('javascript:alert(1)'), '');
      expect(WebsiteBadge.sanitizeUrl('data:text/html,test'), '');
      expect(WebsiteBadge.sanitizeUrl('mailto:user@example.com'), '');
    });

    test('formats clean display text without scheme or leading www', () {
      expect(WebsiteBadge.displayText('https://www.john.dev/'), 'john.dev');
      expect(WebsiteBadge.displayText('http://blog.john.dev/posts'), 'blog.john.dev/posts');
      expect(WebsiteBadge.displayText('invalid'), '');
    });
  });
}
