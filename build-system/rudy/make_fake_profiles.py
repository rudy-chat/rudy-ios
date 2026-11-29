#!/usr/bin/env python3
"""Writes build-system/rudy-fake-codesigning: Telegram's fake provisioning profiles rewritten for Rudy's bundle id
and team id, signed with the same self-signed certificate. They let CI build an unsigned IPA (and simulator builds)
without an Apple account; a real build uses profiles made in the Apple Developer portal.

    python3 build-system/rudy/make_fake_profiles.py [--team RUDYCHAT00] [--bundle org.rudy.chat]
"""
import argparse, datetime, glob, os, plistlib, shutil, subprocess, tempfile, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'build-system', 'fake-codesigning')
DST = os.path.join(ROOT, 'build-system', 'rudy-fake-codesigning')
OLD_TEAM, OLD_BUNDLE = 'C67CF9S4VU', 'ph.telegra.Telegraph'


def rewrite(value, team, bundle):
    if isinstance(value, str):
        return value.replace(OLD_BUNDLE, bundle).replace(OLD_TEAM, team)
    if isinstance(value, list):
        return [rewrite(v, team, bundle) for v in value]
    if isinstance(value, dict):
        return {k: rewrite(v, team, bundle) for k, v in value.items()}
    return value


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--team', default='RUDYCHAT00')
    ap.add_argument('--bundle', default='org.rudy.chat')
    args = ap.parse_args()

    shutil.rmtree(DST, ignore_errors=True)
    os.makedirs(os.path.join(DST, 'profiles'))
    shutil.copytree(os.path.join(SRC, 'certs'), os.path.join(DST, 'certs'))

    tmp = tempfile.mkdtemp()
    p12 = os.path.join(SRC, 'certs', 'SelfSigned.p12')
    cert, key = os.path.join(tmp, 'cert.pem'), os.path.join(tmp, 'key.pem')
    subprocess.check_call(['openssl', 'pkcs12', '-in', p12, '-passin', 'pass:', '-nokeys', '-legacy', '-out', cert])
    subprocess.check_call(['openssl', 'pkcs12', '-in', p12, '-passin', 'pass:', '-nocerts', '-nodes', '-legacy', '-out', key])

    for path in sorted(glob.glob(os.path.join(SRC, 'profiles', '*.mobileprovision'))):
        data = open(path, 'rb').read()
        profile = plistlib.loads(data[data.index(b'<?xml'):data.index(b'</plist>') + len(b'</plist>')])
        profile.pop('DER-Encoded-Profile', None)
        for k in ('AppIDName', 'Name', 'ApplicationIdentifierPrefix', 'TeamIdentifier', 'Entitlements'):
            if k in profile:
                profile[k] = rewrite(profile[k], args.team, args.bundle)
        profile['AppIDName'] = profile.get('AppIDName', '').replace('Telegram', 'Rudy')
        profile['TeamName'] = 'Rudy'
        # Telegram's copies expired; these are only for unsigned builds, so they get a long life
        now = datetime.datetime(2026, 11, 1)
        profile['CreationDate'] = now
        profile['ExpirationDate'] = now.replace(year=now.year + 10)
        profile['TimeToLive'] = 3650
        profile['UUID'] = str(uuid.uuid5(uuid.NAMESPACE_URL, 'rudy:' + profile['Entitlements']['application-identifier'])).upper()
        plist_path = os.path.join(tmp, 'profile.plist')
        with open(plist_path, 'wb') as f:
            plistlib.dump(profile, f, fmt=plistlib.FMT_XML)
        out = os.path.join(DST, 'profiles', os.path.basename(path))
        subprocess.check_call(['openssl', 'smime', '-sign', '-binary', '-nodetach', '-outform', 'der', '-noattr',
                               '-signer', cert, '-inkey', key, '-in', plist_path, '-out', out])
        print(os.path.basename(out), profile['Entitlements']['application-identifier'])
    shutil.rmtree(tmp)


if __name__ == '__main__':
    main()
