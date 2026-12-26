"""Browser checks for the shipped static product site; no external requests needed."""
import argparse
import json
import plistlib
from pathlib import Path
from playwright.sync_api import sync_playwright, expect

parser = argparse.ArgumentParser()
parser.add_argument('--base', default='http://127.0.0.1:8765/docs')
parser.add_argument('--output', default='build/website-ui')
args = parser.parse_args()
base = args.base.rstrip('/') + '/'
output = Path(args.output); output.mkdir(parents=True, exist_ok=True)
root = Path(__file__).resolve().parents[1]
languages = sorted(path.stem for path in (root / 'docs/locales').glob('*.json'))
version = plistlib.loads((root / 'Info.plist').read_bytes())['CFBundleShortVersionString']
release = 'https://github.com/imboni/usb-volume/releases'
assets = f'{release}/download/v{version}'

def check_downloads(page):
    for selector in ('.hero .primary', '.install-actions .button'):
        expect(page.locator(selector)).to_have_attribute('href', f'{assets}/Volo-{version}-arm64.zip')
    expect(page.locator('.release-link')).to_have_attribute('href', f'{release}/tag/v{version}')
    expect(page.locator('.release-link')).to_contain_text(f'Volo v{version}')
    expect(page.locator('.extension-note .button')).to_have_attribute('href', f'{assets}/Volo-BrowserExtension-{version}.zip')
    expect(page.locator('.checksum')).to_have_attribute('href', f'{assets}/SHA256SUMS.txt')
    expect(page.locator('.open-source a')).to_have_attribute('href', 'https://github.com/imboni/usb-volume')
    expect(page.locator('#install-title')).to_contain_text('Volo')
    expect(page.locator('.install-steps')).to_contain_text('Volo.app')
    assert version in page.title()

with sync_playwright() as p:
    browser = p.chromium.launch(channel='chrome', headless=True)
    context = browser.new_context(viewport={'width': 1280, 'height': 900}, device_scale_factor=1)
    page = context.new_page()
    errors = []; page.on('pageerror', lambda error: errors.append(str(error)))
    for language in languages:
        messages = json.loads((root / f'docs/locales/{language}.json').read_text())
        for width in [1280, 375, 320]:
            page.set_viewport_size({'width': width, 'height': 900})
            page.goto(base + '?lang=' + language)
            expect(page.locator('html')).to_have_attribute('data-locale-ready', language)
            expect(page.locator('html')).to_have_attribute('dir', 'rtl' if language == 'ar' else 'ltr')
            expect(page.locator('h1')).to_contain_text(messages['headline1'])
            expect(page).to_have_title(messages['title'])
            expect(page.locator('.brand')).to_have_text('Volo')
            check_downloads(page)
            expect(page.locator('[data-i18n="inputBody"]')).to_be_visible()
            assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), f'Overflow: {language}/{width}'
            # Include the built-in English page and every accessibility attribute.
            assert page.evaluate('''(messages) => {
                const matches = (selector, read, key) => [...document.querySelectorAll(selector)]
                    .every(node => read(node) === messages[node.dataset[key]]);
                return matches('[data-i18n]', node => node.textContent, 'i18n') &&
                    matches('[data-i18n-aria]', node => node.getAttribute('aria-label'), 'i18nAria') &&
                    matches('[data-i18n-alt]', node => node.alt, 'i18nAlt') &&
                    document.querySelector('meta[name="description"]').content === messages.description;
            }''', messages), f'Incorrect translation: {language}/{width}'
            expect(page.locator('#language-status span')).to_be_hidden()
            guide = page.locator('[data-i18n="readGuide"]')
            expected_guide = 'blob/main/README.zh-CN.md' if language.startswith('zh') else '#readme'
            assert guide.get_attribute('href').endswith(expected_guide)
            assert page.locator('.requirements bdi').evaluate('(el) => getComputedStyle(el).direction') == 'ltr'
            # Load even below-fold images to verify every shipped screenshot.
            page.locator('img').evaluate_all('(images) => images.forEach(image => image.loading = "eager")')
            page.wait_for_function('Array.from(document.images).every(image => image.complete && image.naturalWidth > 0)')
            assert page.locator('a.button, select, summary').evaluate_all('(nodes) => nodes.every(node => node.getBoundingClientRect().width > 25)')
            if width == 375:
                page.locator('summary').first.click()
                assert page.locator('details').first.get_attribute('open') is not None
                expect(page.locator('details p').first).to_be_visible()
            if width == 320:
                page.locator('[data-i18n="loginQuestion"]').press('Enter')
                expect(page.locator('[data-i18n="loginAnswer"]')).to_be_visible()
                assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), f'Login FAQ overflow: {language}'
                page.locator('[data-i18n="feedbackQuestion"]').press('Enter')
                expect(page.locator('[data-i18n="feedbackAnswer"]')).to_be_visible()
                assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), f'Feedback FAQ overflow: {language}'
                page.locator('[data-i18n="keysQuestion"]').press('Enter')
                expect(page.locator('[data-i18n="keysAnswer"]')).to_be_visible()
                page.locator('[data-i18n="keysQuestion"]').press('Space')
                expect(page.locator('[data-i18n="keysAnswer"]')).to_be_hidden()
            if language in ['en', 'zh-Hans', 'ar'] and width != 320:
                page.evaluate('window.scrollTo(0, 0)')
                page.screenshot(path=str(output / f'{language}-{width}.png'), full_page=True)

    page.goto(base + '?lang=en')
    expect(page.locator('html')).to_have_attribute('data-locale-ready', 'en')
    page.locator('#language').select_option('ar')
    expect(page.locator('html')).to_have_attribute('lang', 'ar')
    expect(page).to_have_url(base + '?lang=ar')
    page.goto(base)
    expect(page.locator('html')).to_have_attribute('lang', 'ar')
    page.locator('#language').select_option('zh-Hant')
    expect(page.locator('html')).to_have_attribute('dir', 'ltr')
    expect(page.locator('html')).to_have_attribute('lang', 'zh-Hant')
    page.evaluate('''() => { const s=document.querySelector('#language'); for (const code of ['ru','ja','en']) { s.value=code; s.dispatchEvent(new Event('change')); } }''')
    expect(page.locator('html')).to_have_attribute('lang', 'en')
    expect(page.locator('#language')).to_have_value('en')

    # Failed fetch retains the current translated page and restores the picker.
    page.route('**/locales/de.json', lambda route: route.abort())
    page.locator('#language').select_option('de')
    expect(page.locator('#language')).to_have_value('en')
    expect(page.locator('html')).to_have_attribute('lang', 'en')
    expect(page.locator('#language-status span')).to_be_visible()
    page.unroute('**/locales/de.json')

    # An incomplete translation must not leave a mixed-language page or a stale URL.
    page.goto(base + '?lang=zh-Hans')
    expect(page.locator('html')).to_have_attribute('lang', 'zh-Hans')
    page.locator('.brand').click()
    expect(page).to_have_url(base + '?lang=zh-Hans#top')
    page.route('**/locales/it.json', lambda route: route.fulfill(json={'title': 'Incomplete', 'intro': 'Missing keys'}))
    page.locator('#language').select_option('it')
    expect(page.locator('#language')).to_have_value('zh-Hans')
    zh = json.loads((root / 'docs/locales/zh-Hans.json').read_text())
    expect(page.locator('#language-status span')).to_be_visible()
    expect(page.locator('#language-status')).to_have_text(zh['languageError'])
    expect(page.locator('.intro')).to_have_text(zh['intro'])
    expect(page).to_have_title(zh['title'])
    expect(page).to_have_url(base + '?lang=zh-Hans#top')
    page.unroute('**/locales/it.json')
    page.route('**/locales/en.json', lambda route: route.abort())
    page.locator('#language').select_option('en')
    expect(page.locator('html')).to_have_attribute('lang', 'en')
    expect(page.locator('#language-status span')).to_be_hidden()
    page.unroute('**/locales/en.json')

    page.emulate_media(reduced_motion='reduce')
    assert page.locator('.button').first.evaluate('(el) => getComputedStyle(el).transitionDuration') == '0s'
    page.locator('.download').hover()
    page.mouse.down()
    assert page.locator('.download').evaluate('(el) => getComputedStyle(el).transform') == 'none'
    page.mouse.move(0, 0)
    page.mouse.up()
    page.emulate_media(reduced_motion='no-preference')
    page.goto(base + '?lang=en')
    page.keyboard.press('Tab')
    expect(page.locator('html')).to_have_attribute('data-input', 'keyboard')
    assert page.locator('.button').first.evaluate('(el) => getComputedStyle(el).transitionDuration') == '0s'
    expect(page.locator('.skip-link')).to_be_focused()
    page.keyboard.press('Enter')
    expect(page.locator('main')).to_be_focused()

    for requested, expected in [('zh-HK','zh-Hant'), ('zh-SG','zh-Hans'), ('zh-Hans-HK','zh-Hans'),
                                ('zh_Hant_CN','zh-Hant'), ('pt-PT','pt-BR'), ('fr-CA','fr')]:
        page.goto(base + '?lang=' + requested)
        expect(page.locator('html')).to_have_attribute('data-locale-ready', expected)
    fallback = browser.new_context(locale='sv-SE', java_script_enabled=True)
    fallback.add_init_script('Object.defineProperty(window, "localStorage", { get() { throw new Error("Storage disabled"); } });')
    fallback_page = fallback.new_page(); fallback_page.goto(base + '?lang=unknown')
    expect(fallback_page.locator('html')).to_have_attribute('data-locale-ready', 'en')
    fallback.close()
    no_js = browser.new_context(java_script_enabled=False)
    plain = no_js.new_page(); plain.goto(base)
    expect(plain.locator('h1')).to_contain_text('Every sound.')
    expect(plain.locator('.brand')).to_have_text('Volo')
    check_downloads(plain)
    expect(plain.locator('#language')).to_be_hidden()
    no_js.close()
    assert not errors, errors
    context.close(); browser.close()
print(f'Website: {len(languages)} languages × 3 widths; images, RTL, language persistence/races/fallback, keyboard, reduced motion and no-JS passed.')
