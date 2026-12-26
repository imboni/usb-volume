"""Reject incomplete translations and unsafe printf format changes before shipping."""
import json
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def unique_object(pairs):
    result = {}
    for key, value in pairs:
        assert key not in result, f"Duplicate key: {key}"
        result[key] = value
    return result

def formats(text):
    return re.findall(r"%(?:\d+\$)?(?:\.\d+)?[@df]|%%", text)

catalogs = {p.stem: json.loads(p.read_text(), object_pairs_hook=unique_object)
            for p in (ROOT / "Resources/Localization").glob("*.json")}
expected = {"en", "zh-Hans", "zh-Hant", "ja", "ko", "fr", "de", "es", "it", "pt-BR", "ru", "ar", "hi", "id"}
assert set(catalogs) == expected, f"Missing/extra languages: {expected ^ set(catalogs)}"
baseline = catalogs["en"]
info = plistlib.loads((ROOT / "Info.plist").read_bytes())
assert info["CFBundleName"] == info["CFBundleDisplayName"] == "Volo"
extension_codes = {"zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "pt-BR": "pt_BR"}
for language, catalog in catalogs.items():
    assert catalog.keys() == baseline.keys(), f"Incomplete language: {language}"
    name = info["CFBundleDisplayName"]
    assert catalog[info["CFBundleDisplayName"]] == name, (language, "display name")
    assert name in catalog[info["NSAudioCaptureUsageDescription"]], (language, "audio permission")
    extension = ROOT / "BrowserExtension/_locales" / extension_codes.get(language, language) / "messages.json"
    messages = json.loads(extension.read_text(), object_pairs_hook=unique_object)
    assert messages["extensionName"]["message"].startswith(name + " · "), (language, "extension name")
    for key, value in catalog.items():
        assert isinstance(value, str) and value.strip(), (language, key)
        # Old string identifiers remain in source, but must not be shown to users.
        if "USB 音量" in key:
            assert name in value, (language, key, "missing current brand")
        assert formats(value) == formats(key), (language, key, "format mismatch")
        assert value.count("\n") == key.count("\n"), (language, key, "newline mismatch")
for path in (ROOT / "Sources").glob("*.[mh]"):
    # The audio/keyboard controllers store localized errors by key, then
    # resolve them at display time (including after a language change).
    for value in re.findall(r'(?:UVL\(|Failure\(|(?:_lastError|issue|message) = )@"((?:\\.|[^"\\])*)"', path.read_text()):
        key = value.replace(r"\n", "\n").replace(r'\"', '"')
        if not key: continue
        assert key in baseline, f"Untranslated key in {path.name}: {key}"
print(f"Localization resources: {len(catalogs)} languages × {len(baseline)} keys, formats and coverage passed.")
