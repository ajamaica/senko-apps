#!/usr/bin/env python3
"""Seed the normal Kyoto story in a dedicated simulator, or capture a scene.

Install and launch the current Debug app once before --seed. Navigate with
agent-device, verify the named scene, then use --capture to preserve its native
pixels and active-display provenance. No live AI requests or alarms are needed.
"""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import sqlite3
import struct
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
CAMPAIGN = ROOT / 'docs/design/store-screenshots/sources/duo-open'
FIXTURES = ROOT / 'docs/design/store-screenshots/sources/fixtures'
PACKAGE = 'com.usesenko.app'
DUO_DEVICE = 'Senko Duo Kyoto Campaign'
FLAT_DEVICES = {'Senko Store iPhone': 'iphone', 'Senko Store iPad 13': 'ipad'}


def sim(*args, check=True):
    return subprocess.run(['xcrun', 'simctl', *args], check=check,
                          capture_output=True, text=True).stdout.strip()


def seed(device, language='en', locale='en_US', fixtures=None, live=False):
    root = Path(fixtures) if fixtures else FIXTURES
    chats = root / ('chats.json' if fixtures else 'en-US.json')
    sim('terminate', device, PACKAGE, check=False)
    container = Path(sim('get_app_container', device, PACKAGE, 'data'))
    base = container / 'Library/SenkoChat'
    database = base / 'senko.db'
    if not database.exists():
        raise SystemExit('Launch the current app once to create its database.')
    # Flush and stop the simulator's preferences service before editing its
    # plist; otherwise cfprefsd can overwrite the fixtures from its cache.
    # A live seed keeps the simulator booted, so an unfolded Duo stays unfolded.
    if not live:
        sim('shutdown', device)
    backup = Path(tempfile.mkdtemp(prefix='senko-duo-kyoto-backup-'))
    with sqlite3.connect(database) as db, sqlite3.connect(backup / 'senko.db') as saved:
        db.backup(saved)
        now = time.time()
        for fixture in json.loads(chats.read_text()):
            sid = fixture['id']
            assert sid.startswith('store-en-')
            db.execute('DELETE FROM messages WHERE session_id=?', (sid,))
            db.execute('DELETE FROM sessions WHERE id=?', (sid,))
            title = fixture.get('title') or {'store-en-request': 'Kyoto itinerary',
                                             'store-en-image': 'Kyoto travel crew',
                                             'store-en-reminder': 'Flight check-in'}[sid]
            db.execute('INSERT INTO sessions(id,title,model_id,created_at,updated_at,memory_enabled,source) VALUES(?,?,?,?,?,0,?)',
                       (sid, title, 'senko-default', now, now, 'store-fixture'))
            for i, message in enumerate(fixture['messages']):
                parts = json.dumps(message['parts'], ensure_ascii=False, separators=(',', ':'))
                db.execute('INSERT INTO messages(id,session_id,role,parts_json,created_at,sort_order,part_flags) VALUES(?,?,?,?,?,?,1)',
                           (f'{sid}-{i}', sid, message['role'], parts, now + i, i))
        db.commit()
        db.execute('PRAGMA wal_checkpoint(TRUNCATE)')
    for sid, name, folder in [('store-en-image', 'travel-friends.png', FIXTURES), ('store-en-request', 'itinerary.html', root)]:
        target = base / 'senko' / sid / 'attachments' / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(folder / name, target)
    preferences = container / 'Library/Preferences' / (PACKAGE + '.plist')
    settings = plistlib.loads(preferences.read_bytes()) if preferences.exists() else {}
    if preferences.exists():
        shutil.copy2(preferences, backup / preferences.name)
    settings.update({'launchScreen': 3, 'permissionWelcomeCompletedV2': True,
                     'cloudSync.v2.enabled': False, 'appearanceMode': 1,
                     'senkoSubscriptionBannerDismissedV1': True,
                     'AppleLanguages': [language], 'AppleLocale': locale})
    settings['senkoArtifactsV1'] = json.dumps([{
        'id': 'home:Library/SenkoChat/senko/store-en-request/attachments/itinerary.html',
        'title': next((f['title'] for f in json.loads(chats.read_text()) if f['id'] == 'store-en-request'), 'Kyoto itinerary')}]).encode()
    if live:
        sim('spawn', device, 'launchctl', 'kickstart', '-k', 'user/501/com.apple.cfprefsd.xpc.agent', check=False)
    preferences.write_bytes(plistlib.dumps(settings))
    if not live:
        sim('boot', device)
        sim('bootstatus', device, '-b')
    sim('privacy', device, 'grant', 'location', PACKAGE)
    sim('status_bar', device, 'override', '--time', '9:41', '--dataNetwork', 'wifi', '--wifiBars', '3',
        '--cellularBars', '4', '--batteryState', 'charging', '--batteryLevel', '100')
    print(f'Seeded fictional Kyoto scenes. Backup: {backup}')


def capture_flat(device, family, scene):
    file = next(s['capture'] for s in json.loads((ROOT / 'docs/design/store-screenshots/sources/capture-scenes.json').read_text())['slides'] if s['id'] == scene)
    target = ROOT / 'docs/design/store-screenshots/sources/production/captures' / family / 'en-US' / file
    target.parent.mkdir(parents=True, exist_ok=True)
    sim('io', device, 'screenshot', str(target))
    print(target)


def capture(device, scene, pose):
    with tempfile.TemporaryDirectory(prefix='senko-duo-display-') as tmp:
        state_path = Path(tmp) / 'display.json'
        subprocess.run(['xcrun', 'devicectl', 'device', 'info', 'displays',
                        '--device', device, '--json-output', str(state_path)],
                       check=True, capture_output=True)
        state = json.loads(state_path.read_text())['result']
    active = [d for d in state['displays'] if d.get('active')]
    assert len(active) == 1, 'Expected exactly one lit display'
    display = active[0]
    size = [2007, 2853] if pose == 'open' else [1398, 2034]
    assert display['nativeSize'] == size and display['primary'] == (pose == 'closed'), f'Set the Duo to {pose} first'
    campaign = CAMPAIGN if pose == 'open' else CAMPAIGN.with_name('duo-closed')
    target = campaign / 'captures/en-US' / (scene + '.png')
    target.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='senko-duo-capture-') as tmp:
        pending = Path(tmp) / 'capture.png'
        if pose == 'open':
            sim('io', device, 'screenshot', '--display=' + str(display['displayId']), str(pending))
        else:
            subprocess.run(['xcrun', 'devicectl', 'device', 'capture', 'screenshot',
                            '--device', device, '--display-unique-id', display['uniqueId'],
                            '--destination', str(pending), '--timeout', '30'],
                           check=True, capture_output=True)
        data = pending.read_bytes()
    width, height = struct.unpack('>II', data[16:24])
    assert (width, height) == ((2853, 2007) if pose == 'open' else (1398, 2034)), 'Use landscape for open, portrait for closed'
    target.write_bytes(data)
    path = campaign / 'capture-manifest.json'
    manifest = json.loads(path.read_text()) if path.exists() else {}
    # Drop obsolete feature-tour records; captures are replaced one scene at a time.
    valid = {s['id'] for s in json.loads((ROOT / 'docs/design/store-screenshots/sources/capture-scenes.json').read_text())['slides']}
    manifest = {key: value for key, value in manifest.items() if key in valid and value.get('scene') == key}
    manifest[scene] = dict(file=str(target.relative_to(campaign)), scene=scene,
                           sha256=hashlib.sha256(data).hexdigest(), width=width, height=height,
                           device=device, pose=pose, active_display=display, display_state=state,
                           captured_at=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                           source_commit=subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=ROOT, text=True).strip())
    path.write_text(json.dumps(manifest, indent=2) + '\n')
    print(target)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', required=True, help='UDID of the dedicated simulator')
    parser.add_argument('--pose', choices=['open', 'closed'], default='open', help='Display to capture')
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument('--seed', action='store_true')
    action.add_argument('--capture', choices=[s['id'] for s in json.loads((ROOT / 'docs/design/store-screenshots/sources/capture-scenes.json').read_text())['slides']])
    parser.add_argument('--language', default='en')
    parser.add_argument('--locale', default='en_US')
    parser.add_argument('--live', action='store_true', help='Seed without rebooting, for an unfolded Duo')
    parser.add_argument('--fixtures', help='Folder with chats.json and itinerary.html')
    args = parser.parse_args()
    devices = json.loads(sim('list', 'devices', '--json'))['devices']
    device = next((d for group in devices.values() for d in group if d['udid'] == args.device), None)
    if not device or device['name'] not in {DUO_DEVICE, *FLAT_DEVICES} or device['state'] != 'Booted':
        parser.error(f'Use only a booted dedicated simulator: {[DUO_DEVICE, *FLAT_DEVICES]}.')
    if args.seed:
        seed(args.device, args.language, args.locale, args.fixtures, args.live)
    elif device['name'] in FLAT_DEVICES:
        capture_flat(args.device, FLAT_DEVICES[device['name']], args.capture)
    else:
        capture(args.device, args.capture, args.pose)


if __name__ == '__main__':
    main()
