#!/usr/bin/env python3
"""run_android.py <serial> <phone|tablet7|tablet10> <lang...>: seed and capture the store scenes on one emulator."""
import json, shutil, sqlite3, subprocess, sys, tempfile, time, urllib.parse, urllib.request
from pathlib import Path
W = Path(__file__).resolve().parents[3]; B = W / 'build/store-iphone'
F = W / 'docs/design/store-screenshots/sources/fixtures'
ADB = str(Path.home() / 'Library/Android/sdk/platform-tools/adb'); PKG = 'com.usesenko.app'; D = f'/data/user/0/{PKG}/files'
SIZE = {'phone': ('1080x2340', 420), 'tablet7': ('1920x1200', 240), 'tablet10': ('2560x1600', 320)}
ALL = json.loads((F / 'localized.json').read_text())
serial, family, langs = sys.argv[1], sys.argv[2], sys.argv[3:]

def adb(*a, **k): return subprocess.run([ADB, '-s', serial, *a], check=True, stdout=subprocess.PIPE, timeout=120, **k).stdout
def shell(*a): return adb('shell', *a)
def put(source, target):
    shell('run-as', PKG, 'mkdir', '-p', str(Path(target).parent))
    adb('shell', 'run-as', PKG, 'sh', '-c', f"'cat > \"{target}\"'", input=Path(source).read_bytes())
def stop(): shell('am', 'force-stop', PKG)
def start(): shell('am', 'start', '-n', PKG + '/.MainActivity'); time.sleep(5)
def link(uri): shell('am', 'start', '-a', 'android.intent.action.VIEW', '-d', f"'{uri}'", '-n', PKG + '/.MainActivity')
def rpc(method, params):
    adb('forward', 'tcp:15322', 'tcp:5321')
    r = urllib.request.Request('http://127.0.0.1:15322', data=json.dumps(dict(jsonrpc='2.0', id=1, method=method, params=params)).encode(), headers={'Content-Type': 'application/json'})
    return json.load(urllib.request.urlopen(r, timeout=30))

def seed(lang):
    L = ALL[lang]; folder = B / 'langs' / lang; stop()
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        for s in ['', '-wal', '-shm']:
            try: (tmp / f'senko.db{s}').write_bytes(adb('exec-out', 'run-as', PKG, 'cat', f'databases/senko.db{s}'))
            except subprocess.CalledProcessError: pass
        c = sqlite3.connect(tmp / 'senko.db'); now = int(time.time() * 1000)
        c.execute("DELETE FROM messages WHERE session_id NOT LIKE 'store-en-%'"); c.execute("DELETE FROM sessions WHERE id NOT LIKE 'store-en-%'")
        for f in json.loads((folder / 'chats.json').read_text()):
            sid = f['id']
            c.execute('DELETE FROM messages WHERE session_id=?', (sid,)); c.execute('DELETE FROM sessions WHERE id=?', (sid,))
            c.execute('INSERT INTO sessions(id,title,model_id,created_at,updated_at,memory_enabled,edit_count,source) VALUES(?,?,?,?,?,0,0,?)', (sid, f['title'], 'senko-default', now, now, 'store-fixture'))
            for i, m in enumerate(f['messages']):
                c.execute('INSERT INTO messages(id,session_id,role,parts_json,created_at,sort_order,stream_interrupt_count) VALUES(?,?,?,?,?,?,0)', (f'{sid}-{i}', sid, m['role'], json.dumps(m['parts'], ensure_ascii=False), now + i, i))
        c.commit(); c.execute('PRAGMA wal_checkpoint(TRUNCATE)'); c.close()
        put(tmp / 'senko.db', 'databases/senko.db')
    shell('run-as', PKG, 'rm', '-f', 'databases/senko.db-wal', 'databases/senko.db-shm')
    put(F / 'travel-friends.png', 'files/senko-sessions/store-en-image/attachments/travel-friends.png')
    put(folder / 'itinerary.html', 'files/senko-sessions/store-en-request/attachments/itinerary.html')
    put(folder / f"{L['sheet']['file']}.xlsx", f"files/store/{lang}/{L['sheet']['file']}.xlsx")
    put(folder / f"{L['docs']['file']}.docx", f"files/store/{lang}/{L['docs']['file']}.docx")
    from xml.sax.saxutils import escape
    pin = json.dumps([dict(url=f'file://{D}/senko-sessions/store-en-request/attachments/itinerary.html', title=L['itinerary']['title'])], ensure_ascii=False)
    with tempfile.NamedTemporaryFile('w', suffix='.xml', delete=False) as t2:
        t2.write(f"<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n<string name=\"items\">{escape(pin)}</string>\n</map>\n")
    put(t2.name, 'shared_prefs/pinned_artifacts.xml')
    put(F / 'kyoto-bamboo.png', f"files/store/{L['project']['photo']}.png")
    put(F / 'kyoto-morning.mp4', 'files/store/kyoto-morning.mp4'); put(F / 'kyoto-evening.mp4', 'files/store/kyoto-evening.mp4')
    with tempfile.NamedTemporaryFile('w', suffix='.txt', delete=False) as t:
        t.write(f"{L['project']['video']}\n{D}/store/kyoto-morning.mp4\n{D}/store/kyoto-evening.mp4\n")
    put(t.name, 'files/videos-store-clips'); shell('run-as', PKG, 'touch', 'files/videos-ui-fixture')

def capture(lang, name):
    out = B / 'cap' / f'android-{family}' / lang; out.mkdir(parents=True, exist_ok=True)
    data = adb('exec-out', 'screencap', '-p'); (out / f'{name}.png').write_bytes(data[data.find(b'\x89PNG\r\n\x1a\n'):])

size, density = SIZE[family]; shell('wm', 'size', size); shell('wm', 'density', str(density))
shell('settings', 'put', 'global', 'sysui_demo_allowed', '1')
# A size or density change can restart SystemUI, which drops demo mode: wait, then re-enter it so icons are not doubled.
time.sleep(5)
for extra in (['exit'], ['enter'], ['clock', '-e', 'hhmm', '0941'], ['battery', '-e', 'level', '100', '-e', 'plugged', 'false'], ['network', '-e', 'wifi', 'show', '-e', 'level', '4', '-e', 'mobile', 'show', '-e', 'level', '4', '-e', 'datatype', 'none'], ['notifications', '-e', 'visible', 'false']):
    shell('am', 'broadcast', '-a', 'com.android.systemui.demo', '-e', 'command', extra[0], *extra[1:])
for lang in langs:
    if shutil.disk_usage('/').free / 2**30 < 7: raise SystemExit(f'STOP low disk before {lang}')
    tag = {'zh-Hans': 'zh-CN', 'zh-Hant': 'zh-TW'}.get(lang, lang)
    shell('cmd', 'locale', 'set-app-locales', PKG, '--locales', tag)
    with tempfile.NamedTemporaryFile('w', suffix='.xml', delete=False) as t3:
        t3.write(f"<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n<string name=\"app_language\">{tag}</string>\n</map>\n")
    stop(); put(t3.name, 'shared_prefs/appearance_prefs.xml')
    seed(lang); L = ALL[lang]; e = urllib.parse.quote
    scenes = {'home': None, 'image': 'senko://session/store-en-image', 'cards-trip': 'senko://session/store-en-trip', 'cards-flight': 'senko://session/store-en-flight',
              'itinerary': f"senko://session/store-en-request/attachments/itinerary.html?title={e(L['itinerary']['title'])}",
              'sheets': f"senko://store/sheet?path={D}/store/{lang}/{e(L['sheet']['file'])}.xlsx", 'docs': f"senko://store/doc?path={D}/store/{lang}/{e(L['docs']['file'])}.docx",
              'photos': f"senko://store/image?path={D}/store/{e(L['project']['photo'])}.png", 'voice': 'senko://store/voice', 'video': 'senko://store/video'}
    for name, uri in scenes.items():
        stop(); start()
        if uri: link(uri); time.sleep(9)
        capture(lang, name)
    print(f'android-{family} {lang}: done', flush=True)
