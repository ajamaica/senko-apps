#!/usr/bin/env python3
"""Capture the Kyoto sample campaign in an isolated Android emulator.

Seeds fictional examples from the iOS campaign, never a physical device.
No provider credentials, versions, release tracks, or CI settings are changed.
"""
import argparse
import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / 'docs/design/store-screenshots/sources'
ADB = Path.home() / 'Library/Android/sdk/platform-tools/adb'
PACKAGE = 'com.usesenko.app'


def adb(serial, *args, **kwargs):
    return subprocess.run([str(ADB), '-s', serial, *args], check=True,
                          stdout=subprocess.PIPE, **kwargs).stdout


def rpc(method, params=None):
    request = urllib.request.Request('http://127.0.0.1:15322',
        data=json.dumps(dict(jsonrpc='2.0', id=1, method=method, params=params or {})).encode(),
        headers={'Content-Type': 'application/json'})
    response = json.load(urllib.request.urlopen(request, timeout=30))
    if 'error' in response:
        raise RuntimeError(response['error'])
    return response['result']


def put(serial, source, target):
    adb(serial, 'shell', 'run-as', PACKAGE, 'mkdir', '-p', str(Path(target).parent))
    adb(serial, 'shell', 'run-as', PACKAGE, 'sh', '-c', f"'cat > {target}'",
        input=Path(source).read_bytes())


def seed(serial):
    adb(serial, 'shell', 'am', 'force-stop', PACKAGE)
    backup = Path(tempfile.mkdtemp(prefix='senko-campaign-backup-'))
    for suffix in ['', '-wal', '-shm']:
        name = 'senko.db' + suffix
        try:
            (backup / name).write_bytes(adb(serial, 'exec-out', 'run-as', PACKAGE,
                                           'cat', 'databases/' + name))
        except subprocess.CalledProcessError:
            pass
    working = Path(tempfile.mkdtemp(prefix='senko-campaign-seed-'))
    for file in backup.iterdir():
        shutil.copy2(file, working / file.name)
    conn = sqlite3.connect(working / 'senko.db')
    now = int(time.time() * 1000)
    for fixture in json.loads((SOURCES / 'fixtures/en-US.json').read_text()):
        sid = fixture['id']
        assert sid.startswith('store-en-')
        conn.execute('DELETE FROM messages WHERE session_id=?', (sid,))
        conn.execute('DELETE FROM sessions WHERE id=?', (sid,))
        conn.execute('INSERT INTO sessions(id,title,model_id,created_at,updated_at,memory_enabled,edit_count,source) VALUES(?,?,?,?,?,0,0,?)',
                     (sid, fixture['title'], 'senko-default', now, now, 'store-fixture'))
        for i, message in enumerate(fixture['messages']):
            conn.execute('INSERT INTO messages(id,session_id,role,parts_json,created_at,sort_order,stream_interrupt_count) VALUES(?,?,?,?,?,?,0)',
                (f'{sid}-{i}', sid, message['role'], json.dumps(message['parts']), now+i, i))
    conn.commit()
    conn.execute('PRAGMA wal_checkpoint(TRUNCATE)')
    conn.close()
    put(serial, working / 'senko.db', 'databases/senko.db')
    adb(serial, 'shell', 'run-as', PACKAGE, 'rm', '-f', 'databases/senko.db-wal', 'databases/senko.db-shm')
    put(serial, SOURCES / 'fixtures/travel-friends.png',
        'files/senko-sessions/store-en-image/attachments/travel-friends.png')
    put(serial, SOURCES / 'fixtures/itinerary.html',
        'files/senko-sessions/store-en-request/attachments/itinerary.html')
    print(f'Emulator database backup: {backup}', flush=True)
    adb(serial, 'shell', 'am', 'start', '-n', PACKAGE + '/.MainActivity')
    time.sleep(3)


def capture(serial, family, scene):
    target = SOURCES / 'android/captures' / family / 'en-US' / (scene + '.png')
    target.parent.mkdir(parents=True, exist_ok=True)
    data = adb(serial, 'exec-out', 'screencap', '-p')
    # Some Android versions prepend a multi-display warning to stdout.
    signature = b'\x89PNG\r\n\x1a\n'
    offset = data.find(signature)
    if offset < 0:
        raise RuntimeError('screencap did not return a PNG')
    target.write_bytes(data[offset:])
    print(target.relative_to(ROOT), flush=True)


def open_scene(serial, scene):
    adb(serial, 'shell', 'am', 'force-stop', PACKAGE)
    adb(serial, 'shell', 'am', 'start', '-n', PACKAGE + '/.MainActivity')
    time.sleep(2)
    if scene == 'home':
        return
    uri = 'senko://session/store-en-' + scene
    if scene == 'itinerary':
        uri = 'senko://session/store-en-request/attachments/itinerary.html?title=Kyoto%20itinerary'
    adb(serial, 'shell', 'am', 'start', '-a', 'android.intent.action.VIEW',
        '-d', uri, '-n', PACKAGE + '/.MainActivity')
    time.sleep(2)
    ime = adb(serial, 'shell', 'dumpsys', 'input_method').decode()
    if 'mInputShown=true' in ime or 'isInputViewShown=true' in ime:
        adb(serial, 'shell', 'input', 'keyevent', '4')
        time.sleep(1)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--serial', default='emulator-5554')
    p.add_argument('--seed', action='store_true')
    p.add_argument('--open', action='store_true', help='Navigate to the scene before capture')
    p.add_argument('--family', choices=['phone', 'tablet7', 'tablet10'], default='phone')
    p.add_argument('--scene', choices=['home', 'request', 'browser', 'image', 'itinerary', 'reminder'])
    a = p.parse_args()
    if a.open and a.scene == 'browser':
        p.error('Navigate to the public Kyoto page in the app, then capture without --open.')
    if not a.serial.startswith('emulator-'):
        p.error('Only an isolated emulator may be used for store fixtures.')
    avd = adb(a.serial, 'emu', 'avd', 'name').decode().splitlines()[0]
    if avd != 'Senko_Browser_QA':
        p.error('Expected the dedicated Senko_Browser_QA capture emulator.')
    adb(a.serial, 'forward', 'tcp:15322', 'tcp:5321')
    if a.seed:
        seed(a.serial)
        rpc('debug.senkoConfig.exec', {'subcommand':'set', 'path':'appearance.theme', 'value_json':'"light"'})
    if a.scene:
        if a.open:
            open_scene(a.serial, a.scene)
        capture(a.serial, a.family, a.scene)


if __name__ == '__main__':
    main()
