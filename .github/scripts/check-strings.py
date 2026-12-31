#!/usr/bin/env python3
"""Every text that the code shows has to be in the string catalog of the app, in all languages.

It looks for the usual calls (Text("..."), String(localized: "...")) and for sentences that are handed over as
plain strings, which the system does not translate.
"""
import json
import re
import subprocess
import sys

CATALOG = "CryptCloudViewer/CryptCloudViewer/Localizable.xcstrings"
LANGUAGES = ("ja", "pl")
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

for key, entry in catalog.items():
    if entry.get("shouldTranslate") is False:
        continue
    values = entry.get("localizations", {})
    wanted = sorted(re.findall(SPECIFIER, key))
    for language in LANGUAGES:
        value = values.get(language, {}).get("stringUnit", {}).get("value")
        if not value:
            error(CATALOG, f"no {language} for: {key}")
        elif sorted(re.sub(r"\d+\$", "", x) for x in re.findall(SPECIFIER, value)) != wanted:
            error(CATALOG, f"other values in {language} than in: {key}")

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

print(f"{len(catalog)} texts")
sys.exit(failed)
