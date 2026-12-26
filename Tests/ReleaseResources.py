"""Release contracts: shipped metadata, complete languages, and local docs links."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit
import argparse
import json
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--app', type=Path, help='Also compare a built .app to its source resources.')
args = parser.parse_args()

def load_json(path):
    def pairs(items):
        result = {}
        for key, value in items:
            assert key not in result, f'Duplicate key {key} in {path}'
            result[key] = value
        return result
    return json.loads(path.read_text(), object_pairs_hook=pairs)

info = plistlib.loads((ROOT / 'Info.plist').read_bytes())
version = info['CFBundleShortVersionString']
manifest = load_json(ROOT / 'BrowserExtension/manifest.json')
assert manifest['version'] == version, 'Native and browser versions must match'
# Check each icon at the size where Finder, the site or the toolbar will use it.
def check_icon(path, size):
    png = path.read_bytes()
    assert png[:8] == b'\x89PNG\r\n\x1a\n' and png[12:16] == b'IHDR', path
    assert png[16:24] == size.to_bytes(4, 'big') * 2, f'Wrong icon size: {path}'

check_icon(ROOT / 'Resources/AppIcon.png', 1024)
check_icon(ROOT / 'docs/assets/app-icon.png', 256)
icons = manifest['icons']
assert set(icons) == {'16', '32', '48', '128'}
for size, filename in icons.items():
    check_icon(ROOT / 'BrowserExtension' / filename, int(size))
icns = (ROOT / 'Resources' / info['CFBundleIconFile']).with_suffix('.icns').read_bytes()
assert icns[:4] == b'icns' and int.from_bytes(icns[4:8], 'big') == len(icns)
languages = set(info['CFBundleLocalizations'])
website_files = list((ROOT / 'docs/locales').glob('*.json'))
assert {path.stem for path in website_files} == languages
english = load_json(ROOT / 'docs/locales/en.json')
for path in website_files:
    messages = load_json(path)
    assert messages.keys() == english.keys(), f'Incomplete website locale: {path.stem}'
    assert all(isinstance(value, str) and value.strip() for value in messages.values())
    assert not any('<script' in value.lower() for value in messages.values())

class Links(HTMLParser):
    def __init__(self):
        super().__init__(); self.links = []; self.keys = set(); self.ids = set(); self.languages = set()
    def handle_starttag(self, tag, pairs):
        attrs = dict(pairs)
        self.links.extend(attrs[key] for key in ('href', 'src') if attrs.get(key))
        self.keys.update(attrs[key] for key in ('data-i18n', 'data-i18n-alt', 'data-i18n-aria') if attrs.get(key))
        if 'id' in attrs:
            assert attrs['id'] not in self.ids, f'Duplicate HTML ID: {attrs["id"]}'
            self.ids.add(attrs['id'])
        if tag == 'option': self.languages.add(attrs['value'])

for relative in ['docs/index.html', 'README.md', 'README.zh-CN.md', 'CONTRIBUTING.md']:
    path = ROOT / relative
    content = path.read_text()
    parsed = Links(); parsed.feed(content)
    links = parsed.links + re.findall(r'(?<!!)\[[^\]]+\]\(([^)]+)\)', content)
    if relative in ('docs/index.html', 'README.md', 'README.zh-CN.md'):
        prefix = f'https://github.com/imboni/usb-volume/releases/download/v{version}/'
        expected = {prefix + name for name in (f'Volo-{version}-arm64.zip',
                    f'Volo-BrowserExtension-{version}.zip', 'SHA256SUMS.txt')}
        assert expected.issubset(links), f'Missing release assets in {relative}: {expected - set(links)}'
    for link in links:
        url = urlsplit(link)
        if '/releases/download/' in link or '/releases/tag/' in link:
            assert f'/v{version}/' in link or link.endswith(f'/v{version}'), f'Stale release: {link}'
        if url.scheme or url.netloc: continue
        if not url.path:
            if relative.endswith('.html'): assert url.fragment in parsed.ids
            continue
        target = (path.parent / unquote(url.path)).resolve()
        assert target.is_relative_to(ROOT), f'Local link leaves checkout: {link}'
        assert target.exists(), f'Missing local file: {relative} → {link}'
    if relative == 'docs/index.html':
        assert parsed.keys == english.keys() - {'title', 'description'}
        assert parsed.languages == languages

for language in ['en', 'zh', 'ar']:
    for kind in ['mixer-light', 'mixer-dark'] + (['browser-light'] if language != 'ar' else []):
        image = ROOT / f'docs/assets/{kind}-{language}.png'
        assert image.read_bytes().startswith(b'\x89PNG\r\n\x1a\n'), f'Missing screenshot: {image}'
assert (ROOT / f'releases/v{version}.md').exists()
assert f'## {version}' in (ROOT / 'CHANGELOG.md').read_text()
assert manifest.get('default_locale') == 'en'
extension_codes = {'zh-Hans': 'zh_CN', 'zh-Hant': 'zh_TW', 'pt-BR': 'pt_BR'}
assert {p.name for p in (ROOT / 'BrowserExtension/_locales').iterdir() if p.is_dir()} == {extension_codes.get(code, code) for code in languages}
print(f'Release {version}: versions, {len(languages)} website/extension languages, {len(english)} website keys, links and screenshots passed.')

if args.app:
    contents = args.app / 'Contents'
    resources = contents / 'Resources'
    assert plistlib.loads((contents / 'Info.plist').read_bytes()) == info
    assert (contents / 'MacOS' / info['CFBundleExecutable']).is_file()
    assert (resources / 'AppIcon.icns').read_bytes() == (ROOT / 'Resources/AppIcon.icns').read_bytes()
    assert (resources / 'LICENSE').read_bytes() == (ROOT / 'LICENSE').read_bytes()
    assert {p.stem for p in resources.glob('*.lproj')} == languages
    for language in languages:
        source = load_json(ROOT / f'Resources/Localization/{language}.json')
        folder = resources / f'{language}.lproj'
        assert plistlib.loads((folder / 'Localizable.strings').read_bytes()) == source, language
        localized = plistlib.loads((folder / 'InfoPlist.strings').read_bytes())
        assert localized['CFBundleDisplayName'] == source[info['CFBundleDisplayName']], language
        assert localized['NSAudioCaptureUsageDescription'] == source[info['NSAudioCaptureUsageDescription']], language

    extension = ROOT / 'BrowserExtension'
    files = {p.name: p for p in extension.iterdir() if p.suffix in {'.js', '.html', '.css'} or
             p.name in {'manifest.json', 'README.md'}}
    files.update({str(p.relative_to(extension)): p for p in extension.glob('_locales/*/messages.json')})
    files.update({name: extension / name for name in icons.values()})
    files['LICENSE'] = ROOT / 'LICENSE'
    shipped = resources / 'BrowserExtension'
    actual = {str(p.relative_to(shipped)) for p in shipped.rglob('*') if p.is_file()}
    assert actual == files.keys(), f'Missing or unexpected extension files: {actual ^ files.keys()}'
    for name, path in files.items():
        assert path.read_bytes() == (shipped / name).read_bytes(), f'Stale extension file: {name}'
    print(f'Built application: {len(languages)} native catalogs and {len(files)} extension files match source.')
