#!/usr/bin/env python3
"""Every text that the code shows has to be in the string catalog of the app, in all languages.

It looks for the usual calls (Text("..."), String(localized: "...")) and for sentences that are handed over as
plain strings, which the system does not translate.
"""
import glob
import json
import re
import subprocess
import sys

CATALOG = "CryptCloudViewer/CryptCloudViewer/Localizable.xcstrings"
# the plural forms of each language (https://www.unicode.org/cldr/charts/latest/supplemental/language_plural_rules.html)
LANGUAGES = {"fr": {"one", "other"}, "ja": {"other"}, "pl": {"one", "few", "many", "other"}}
SPECIFIER = r"%(?:\d+\$)?(?:lld|llu|ld|lf|@|d|u|f|\.\d+f)"
BRACKETS = r"\\\((?:[^()]|\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\))*\)"
LITERAL = r'"((?:' + BRACKETS + r'|[^"\\]|\\.)*)"'
CALLS = re.compile(
    r"\b(?:Text|Button|Label|Toggle|Section|Picker|TextField|SecureField|LabeledContent|DatePicker|Stepper|NavigationLink|Link"
    r"|Menu|ProgressView|ContentUnavailableView|navigationTitle|alert|confirmationDialog|accessibilityLabel)\(\s*" + LITERAL
    + r"|localized:\s*" + LITERAL)
PLAIN = re.compile(
    r"\b(?:lastAuthError|errorMessage|errorTitle|listError|smbError|credentialError)\s*=\s*" + LITERAL
    + r"|(?:\.failed|showError|SSHError\.\w+)\(\s*" + LITERAL)

failed = False


def error(place, text):
    global failed
    failed = True
    print(f"::error file={place}::{text}")


def shape(text):
    """The key without the types of its values"""
    return re.sub(SPECIFIER, "%@", text)


with open(CATALOG, encoding="utf-8") as file:
    catalog = json.load(file)["strings"]
with open(CATALOG.replace("Localizable", "InfoPlist"), encoding="utf-8") as file:
    questions = json.load(file)["strings"]

for key, entry in [*catalog.items(), *questions.items()]:
    if entry.get("shouldTranslate") is False:
        continue
    values = entry.get("localizations", {})
    wanted = sorted(re.findall(SPECIFIER, key))
    for language in LANGUAGES:
        node = values.get(language, {})
        forms = node.get("variations", {}).get("plural")
        if forms is not None and set(forms) != LANGUAGES[language]:
            error(CATALOG, f"the plural forms of {language} are {', '.join(sorted(LANGUAGES[language]))}: {key}")
        for unit in [node] if forms is None else forms.values():
            value = unit.get("stringUnit", {}).get("value")
            if not value:
                error(CATALOG, f"no {language} for: {key}")
            elif sorted(re.sub(r"\d+\$", "", x) for x in re.findall(SPECIFIER, value)) != wanted:
                error(CATALOG, f"other values in {language} than in: {key}")

# the player and the converter have their own lists
for name in glob.glob("ff*/ff*/en.lproj/Localizable.strings"):
    keys = {}
    for language in ("en", *LANGUAGES):
        path = name.replace("en.lproj", f"{language}.lproj")
        try:
            with open(path, encoding="utf-8") as file:
                keys[language] = set(re.findall(r'^"([^"]+)"\s*=\s*"[^"]+";', file.read(), re.M))
        except FileNotFoundError:
            keys[language] = set()
        if keys[language] != keys["en"]:
            error(path, f"not the same texts as in English: {', '.join(sorted(keys[language] ^ keys['en'])[:5])}")

shapes = {shape(key) for key in catalog}
for name in subprocess.check_output(["git", "ls-files", "*.swift"], text=True).split("\n"):
    if not name or name.startswith("tests/"):
        continue
    with open(name, encoding="utf-8") as file:
        code = file.read()
    for match in CALLS.finditer(code):
        text = next(x for x in match.groups() if x is not None)
        text = re.sub(BRACKETS, "\0", text).replace("%", "%%").replace("\0", "%@")
        text = text.replace('\\"', '"').replace("\\n", "\n").replace("\\'", "'")
        if re.search(r"[A-Za-z]{2}", text.replace("%@", "")) and shape(text) not in shapes:
            error(f"{name},line={code.count(chr(10), 0, match.start()) + 1}", f"not in the string catalog: {text}")
    for match in PLAIN.finditer(code):
        text = next(x for x in match.groups() if x is not None)
        if " " in text:
            error(f"{name},line={code.count(chr(10), 0, match.start()) + 1}", f"not translated, use String(localized:): {text}")

print(f"{len(catalog)} texts, languages: en, {', '.join(LANGUAGES)}")
sys.exit(failed)
