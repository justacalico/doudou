from html.parser import HTMLParser
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parent
HTML = (ROOT / 'index.html').read_text(encoding='utf-8')
CSS = (ROOT / 'styles.css').read_text(encoding='utf-8')
JS = (ROOT / 'app.js').read_text(encoding='utf-8')


class PageParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self.tags = []
        self.text = []

    def handle_starttag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))

    def handle_startendtag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))

    def handle_data(self, data):
        if data.strip():
            self.text.append(data.strip())


PAGE = PageParser()
PAGE.feed(HTML)


def attrs_for(tag, **matches):
    found = []
    for name, attrs in PAGE.tags:
        if name != tag:
            continue
        if all(attrs.get(key) == value for key, value in matches.items()):
            found.append(attrs)
    return found


class StaticLandingTest(unittest.TestCase):
    def test_required_copy_is_present_in_order(self):
        required = [
            'Every song you have.',
            'On every screen you own.',
            'Streams from',
            'Your server, on every screen.',
            'It looks like your music.',
            'Everything a player should do.',
            'The fine print, up front.',
            'Get Doudou.',
            'Questions, answered.',
        ]
        positions = []
        joined = '\n'.join(PAGE.text)
        for text in required:
            self.assertIn(text, joined)
            positions.append(joined.index(text))
        self.assertEqual(positions, sorted(positions))

    def test_nav_matches_flutter_landing_nav(self):
        icon = attrs_for('img', **{'class': 'nav-icon'})
        self.assertEqual(len(icon), 1)
        self.assertEqual(icon[0]['width'], '30')
        self.assertEqual(icon[0]['height'], '30')
        self.assertEqual(len(attrs_for('a', href='#download')), 2)
        self.assertIn('Doudou', PAGE.text)

    def test_backend_strip_order_is_preserved(self):
        joined = '\n'.join(PAGE.text)
        names = ['Subsonic', 'OpenSubsonic', 'Jellyfin', 'Plex', 'YouTube Music']
        backend_text = joined[joined.index('Streams from'):]
        positions = [backend_text.index(name) for name in names]
        self.assertEqual(positions, sorted(positions))

    def test_all_feature_tiles_are_present(self):
        for title in [
            'Offline downloads',
            'Synced lyrics',
            'Radio mode',
            'Android TV',
            'Discord presence',
            'Gapless playback',
            'In the car',
            'Transcoding',
            'Dynamic themes',
        ]:
            self.assertIn(title, PAGE.text)

    def test_spec_sheet_values_are_preserved(self):
        for value in [
            'Android, Android TV, iOS, macOS, Windows, Linux',
            'Subsonic, OpenSubsonic, Jellyfin, Plex, YouTube Music',
            'Songs, albums and playlists, kept inside the app',
            'GPL-3.0',
            'Free',
            'gitlab.com/Openlyst/doudou',
        ]:
            self.assertIn(value, PAGE.text)

    def test_faq_accordion_markup_is_complete(self):
        questions = attrs_for('button', **{'class': 'faq-question', 'type': 'button'})
        self.assertEqual(len(questions), 4)
        self.assertTrue(all(attrs.get('aria-expanded') == 'false' for attrs in questions))
        self.assertIn('Can I listen away from home?', PAGE.text)
        self.assertIn('It is disabled in Play Store builds to comply with Google policy. Other builds include it.', PAGE.text)

    def test_local_assets_exist_and_remote_links_do_not_use_openlyst_ink(self):
        local_refs = []
        for tag, attrs in PAGE.tags:
            for key in ('src', 'href'):
                value = attrs.get(key)
                if value and not value.startswith(('http://', 'https://', '#')):
                    local_refs.append(value)
        self.assertGreater(len(local_refs), 0)
        for ref in local_refs:
            self.assertTrue((ROOT / ref).is_file(), ref)
        for tag, attrs in PAGE.tags:
            for key in ('src', 'href'):
                self.assertNotIn('openlyst.ink', attrs.get(key, ''))
        self.assertIn('https://gitlab.com/Openlyst/doudou/-/releases', HTML)

    def test_screenshots_keep_their_original_dimensions(self):
        import struct
        expected = {
            'assets/icon.png': (256, 256),
            'assets/screens/home.jpg': (1194, 2560),
            'assets/screens/nowplaying.jpg': (1194, 2560),
            'assets/screens/albums.jpg': (1194, 2560),
            'assets/screens/desktop.png': (3106, 1806),
        }
        for path, dimensions in expected.items():
            data = (ROOT / path).read_bytes()
            if data[:8] == b'\x89PNG\r\n\x1a\n':
                size = struct.unpack('>II', data[16:24])
            else:
                self.assertEqual(data[:2], b'\xff\xd8')
                pos = 2
                size = None
                while pos < len(data):
                    self.assertEqual(data[pos], 0xFF)
                    marker = data[pos + 1]
                    length = struct.unpack('>H', data[pos + 2:pos + 4])[0]
                    if marker in (0xC0, 0xC1, 0xC2):
                        size = (struct.unpack('>H', data[pos + 7:pos + 9])[0], struct.unpack('>H', data[pos + 5:pos + 7])[0])
                        break
                    pos += 2 + length
                self.assertIsNotNone(size)
            self.assertEqual(size, dimensions)

    def test_css_preserves_flutter_design_tokens(self):
        for token in [
            '--paper: #fbfafd;',
            '--paper2: #f2f1f6;',
            '--ink: #1f1c29;',
            '--ink2: #4a4659;',
            '--muted: #6a657c;',
            '--rule: #dfdde7;',
            '--rule2: #ece9f2;',
            '--accent: #7c3aed;',
            '--accent-deep: #6428d8;',
            '--ease-out: cubic-bezier(0.16, 1, 0.3, 1);',
            '--ease-in-out: cubic-bezier(0.65, 0, 0.35, 1);',
        ]:
            self.assertIn(token, CSS)
        for weight in (400, 500, 600, 700):
            self.assertRegex(CSS, rf'font-weight: {weight};')
        self.assertIn('height: 64px;', CSS)
        self.assertIn('max-width: 1200px;', CSS)
        self.assertIn('grid-template-columns: 11fr 9fr;', CSS)
        self.assertIn('padding: 144px 0;', CSS)
        self.assertIn('letter-spacing: -2.2px;', CSS)
        self.assertIn('@media (max-width: 960px)', CSS)
        self.assertIn('@media (max-width: 640px)', CSS)
        self.assertIn('@media (prefers-reduced-motion: reduce)', CSS)

    def test_javascript_preserves_nav_reveal_and_accordion_behavior(self):
        self.assertIn('window.scrollY > 8', JS)
        self.assertIn('IntersectionObserver', JS)
        self.assertIn('observer.unobserve(entry.target)', JS)
        self.assertIn("rootMargin: '0px 0px -8% 0px'", JS)
        self.assertIn('shouldOpen', JS)
        self.assertRegex(JS, r'for \(const other of faqItems\)')
        self.assertIn("setAttribute('aria-expanded', 'true')", JS)
        self.assertIn('prefers-reduced-motion: reduce', JS)

    def test_static_site_has_no_flutter_runtime_dependency(self):
        self.assertNotRegex(HTML, r'flutter(_bootstrap)?\.js')
        self.assertNotIn('serviceWorkerVersion', HTML)
        self.assertFalse((ROOT / 'pubspec.yaml').exists())


if __name__ == '__main__':
    unittest.main()
