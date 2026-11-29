#!/usr/bin/env python3
"""Rudy wording and links for the iOS sources (the same rules as the Android app's):

- t.me, telegram.me, telegram.dog and telegram.org become rudy.chat in code, link-parsing patterns (also their
  regex-escaped forms such as t\\.me), tests and strings; subdomains keep their prefix (desktop.telegram.org ->
  desktop.rudy.chat, username.t.me -> username.rudy.chat).
- "Telegram" becomes "Rudy" in the values (never the keys) of every Localizable.strings and InfoPlist.strings.

    python3 build-system/rudy/rebrand_text.py
"""
import glob, os, re

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CODE_EXT = ('.swift', '.m', '.mm', '.h', '.c', '.cpp', '.strings', '.plist', '.json', '.js', '.html')

# (?<![\w-]) keeps e.g. "at.me" or "pet.me" untouched; (?![\w-]) keeps "t.mention" untouched
DOMAIN = re.compile(r'(?<![\w-])(t|telegram)(\\\\\.|\\\.|\.)(me|dog|org)(?![\w-])')


def replace_domains(text):
    def repl(m):
        name, dot, tld = m.group(1), m.group(2), m.group(3)
        if name == 't' and tld != 'me':
            return m.group(0)
        return 'rudy' + dot + 'chat'
    return DOMAIN.sub(repl, text)


STRING_LINE = re.compile(r'^(\s*"(?:[^"\\]|\\.)*"\s*=\s*")((?:[^"\\]|\\.)*)(";.*)$')
# "Telegram" as a word, not inside a URL path or a username (rudy.chat/TelegramTips, @TelegramTips)
WORD = re.compile(r'(?:(?<![/@\w])|(?<=\\n)|(?<=\\t))Telegram(?=\b|[A-Z]|’|\')')


def rebrand_strings(text):
    out = []
    for line in text.split('\n'):
        m = STRING_LINE.match(line)
        if m:
            line = m.group(1) + WORD.sub('Rudy', m.group(2)) + m.group(3)
        out.append(line)
    return '\n'.join(out)


def main():
    changed = 0
    for top in ('submodules', 'Telegram'):
        for dirpath, dirnames, filenames in os.walk(os.path.join(ROOT, top)):
            dirnames[:] = [d for d in dirnames if not d.startswith('.')]
            for name in filenames:
                if not name.endswith(CODE_EXT):
                    continue
                path = os.path.join(dirpath, name)
                try:
                    raw = open(path, 'rb').read()
                    text = raw.decode('utf-8')
                    encoding = 'utf-8'
                except UnicodeDecodeError:
                    try:
                        text = raw.decode('utf-16')
                        encoding = 'utf-16'
                    except UnicodeDecodeError:
                        continue
                new = replace_domains(text)
                if name in ('Localizable.strings', 'InfoPlist.strings'):
                    new = rebrand_strings(new)
                if new != text:
                    with open(path, 'w', encoding=encoding, newline='') as f:
                        f.write(new)
                    changed += 1
    print('changed', changed, 'files')


if __name__ == '__main__':
    main()
