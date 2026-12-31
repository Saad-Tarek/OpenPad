#!/usr/bin/env python3
"""Shows the app as OpenPad. Run again after merging a new OpenMinis version; safe to repeat.

Only text people see changes. Bundle IDs, file paths and the /var/minis folder stay, so chats and keys are kept.
Text about OpenMinis itself, or its other apps, keeps the original name.
"""
import glob, re
from pathlib import Path

IOS = Path(__file__).resolve().parent.parent / "src/ios"
NAME = "OpenPad"
WORD = re.compile(r"(?<![A-Za-z/._])Minis(?![A-Za-z_])")
KEEP = ("Minis on GitHub", "Minis for iPad", "Minis on a Mac, iPhone")

# Strings catalog: the keys must stay as they are in the code; only the shown values change.
catalog = IOS / "Localizable.xcstrings"
lines, key, changed = [], "", 0
for line in catalog.read_text(encoding="utf-8").split("\n"):
    if m := re.match(r'^    "(.*)" : \{$', line):
        key = m[1]
    if re.match(r'^\s+"value" : "', line) and not any(k in key for k in KEEP):
        head, value = line.split(' : ', 1)
        new = WORD.sub(NAME, value).replace("iPad Agent", NAME)
        changed += new != value
        line = f"{head} : {new}"
    lines.append(line)
catalog.write_text("\n".join(lines), encoding="utf-8")

files = [*glob.glob(str(IOS / "*.lproj/InfoPlist.strings")), *glob.glob(str(IOS / "*.lproj/AppShortcuts.strings"))]
for f in map(Path, files):
    # "key" = "value"; keep keys, which the system looks up.
    text = f.read_text(encoding="utf-8")
    f.write_text(re.sub(r'(=\s*")(.*?)("\s*;)', lambda m: m[1] + WORD.sub(NAME, m[2]) + m[3], text), encoding="utf-8")

plist = IOS / "Info.plist"
text = plist.read_text(encoding="utf-8")
plist.write_text(re.sub(r"<string>(Minis |Allow Minis |iPad Agent<)(.*)",
    lambda m: "<string>" + m[1].replace("Minis", NAME).replace("iPad Agent", NAME) + m[2], text), encoding="utf-8")


# Text written in the code itself: screens, messages and what the AI is told about the app.
# Only sentences (a literal with a space) change. A bare "Minis" may name a folder, a key or a
# keychain entry, and renaming one of those would lose chats or the AI key.
SENTENCE = re.compile(r"(?<![A-Za-z0-9/._\-:$@])Minis(?![A-Za-z0-9_])(?![./:\-][A-Za-z0-9])")
LITERAL = re.compile(r'"(?:[^"\\\n]|\\.)*"')

def rename(text):
    return text if any(k in text for k in KEEP) else SENTENCE.sub(NAME, text)

swift_changed = 0
for f in sorted([*IOS.rglob("*.swift"), *IOS.rglob("*.m")]):
    rel = f.relative_to(IOS).as_posix()
    if rel.startswith(("MinisTests/", "Debug/")) or "/Tests/" in rel:
        continue
    out, block = [], False
    for line in f.read_text(encoding="utf-8").split("\n"):
        new = line
        if line.count('"""') % 2 == 1:
            block = not block
        elif block:
            new = rename(line)
        elif not line.lstrip().startswith("//"):
            new = LITERAL.sub(lambda m: rename(m[0]) if " " in m[0] else m[0], line)
        swift_changed += new != line
        out.append(new)
    f.write_text("\n".join(out), encoding="utf-8")

# The catalog's keys are those same sentences, so they change the same way and keep their translations.
import json
data = json.loads(catalog.read_text(encoding="utf-8"))
keys = 0
strings = {}
for key, value in data["strings"].items():
    new = rename(key) if " " in key else key
    keys += new != key
    strings.setdefault(new, value)
data["strings"] = strings
# Written the way Xcode writes it, so the file differs only where the text does.
text = json.dumps(data, ensure_ascii=False, indent=2, separators=(",", " : "))
catalog.write_text(re.sub(r"(?m)^(\s*)(.*) : \{\}(,?)$", r"\1\2 : {\n\n\1}\3", text), encoding="utf-8")

# A few bare names that are only ever shown, never used to find anything.
SHOWN = {
    "Views/Settings/AboutView.swift": [('Text("Minis")', f'Text("{NAME}")')],
    "Views/Chat/ToolLiveSheet.swift": [('return "Minis"', f'return "{NAME}"')],
    "Views/ContentView/ContentView+Export.swift": [('"User" : "Minis"', f'"User" : "{NAME}"')],
    "Views/Chat/PrintHelper.swift": [('? "Minis" :', f'? "{NAME}" :')],
    "Agent/BrowserUse/BrowserUseManager.swift": [('pageTitle.isEmpty ? "Minis"', f'pageTitle.isEmpty ? "{NAME}"')],
    "Agent/Session/MCPOAuthDiscovery.swift": [('"client_name": "Minis"', f'"client_name": "{NAME}"')],
    "Agent/Handoff/HandoffExporter.swift": [('?? "Minis"', f'?? "{NAME}"'), ('? "Minis" : safe', f'? "{NAME}" : safe')],
}
for rel, pairs in SHOWN.items():
    f = IOS / rel
    text = f.read_text(encoding="utf-8")
    for old, new in pairs:
        text = text.replace(old, new)
    f.write_text(text, encoding="utf-8")

print(f"{changed} catalog values, {keys} catalog keys and {swift_changed} lines of code changed")
