#!/usr/bin/env python3
"""run_tour.py <udid> <family> <lang...>: seed and capture every scene per language on one simulator."""
import glob, json, os, re, shutil, subprocess, sys, threading, time
from pathlib import Path
W = Path(__file__).resolve().parents[3]
B = W / 'build/store-iphone'
LOCALES = dict(en='en_US', de='de_DE', es='es_ES', fr='fr_FR', ja='ja_JP', ko='ko_KR', ru='ru_RU', id='id_ID', ms='ms_MY',
               th='th_TH', tr='tr_TR', pl='pl_PL', ro='ro_RO', hi='hi_IN', uk='uk_UA', it='it_IT', vi='vi_VN', nl='nl_NL', ar='ar_SA', **{'zh-Hans': 'zh_CN', 'zh-Hant': 'zh_TW', 'pt-BR': 'pt_BR'})
SCENES = {'test0Home': 'home', 'test1Image': 'image', 'test2Trip': 'cards-trip', 'test3Flight': 'cards-flight', 'test4Itinerary': 'itinerary',
          'test5Sheets': 'sheets', 'test6Docs': 'docs', 'test7Photos': 'photos', 'test8Voice': 'voice', 'test9Video': 'video'}
ALL = json.loads((W / 'docs/design/store-screenshots/sources/fixtures/localized.json').read_text())
udid, family, langs = sys.argv[1], sys.argv[2], sys.argv[3:]
DISPLAY = {'duo-closed': ['--display=1'], 'duo-open': ['--display=3']}
APP = W / 'build/DDsim/Build/Products/Debug-iphonesimulator/Senko.app'
RUN = sorted(glob.glob(str(W / 'build/DDsim/Build/Products/*.xctestrun')))[-1]

def sim(*a, check=True, timeout=120):
    return subprocess.run(['xcrun', 'simctl', *a], capture_output=True, text=True, check=check, timeout=timeout).stdout.strip()

def watcher(req, out, stop):
    while not stop.is_set():
        if shutil.disk_usage('/').free / 2**30 < 5:
            print('STOP low disk during capture', flush=True)
            subprocess.run(['pkill', '-P', str(os.getpid())]); os._exit(3)
        for f in list(req.glob('*.req')):
            name = f.stem
            sim('io', udid, 'screenshot', *DISPLAY.get(family, []), str(out / f'{name}.png'), check=False, timeout=45)
            f.unlink(missing_ok=True); (req / f'{name}.done').touch()
        time.sleep(0.25)

def ensure_app():
    sim('install', udid, str(APP))
    sim('launch', udid, 'com.usesenko.app')
    container = Path(sim('get_app_container', udid, 'com.usesenko.app', 'data'))
    for _ in range(60):
        if (container / 'Library/SenkoChat/senko.db').exists(): return
        time.sleep(1)
    raise SystemExit('no database')

def tour(lang, only, log):
    L = ALL[lang]; req = B / 'req' / f'{family}-{lang}'; out = B / 'cap' / family / lang
    req.mkdir(parents=True, exist_ok=True); out.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, DEVELOPER_DIR='/Applications/Xcode.app/Contents/Developer', TEST_RUNNER_STORE_REQ=str(req),
               TEST_RUNNER_STORE_FIX=str(B / 'langs' / lang), TEST_RUNNER_STORE_LANG=lang, TEST_RUNNER_STORE_LOCALE=LOCALES[lang],
               TEST_RUNNER_STORE_ASSETS=str(W / 'docs/design/store-screenshots/sources/fixtures'),
               TEST_RUNNER_STORE_SHEET=L['sheet']['file'], TEST_RUNNER_STORE_DOC=L['docs']['file'],
               TEST_RUNNER_STORE_PHOTO=L['project']['photo'], TEST_RUNNER_STORE_VIDEO=L['project']['video'])
    stop = threading.Event(); t = threading.Thread(target=watcher, args=(req, out, stop)); t.start()
    cmd = ['xcodebuild', 'test-without-building', '-xctestrun', RUN, '-destination', f'platform=iOS Simulator,id={udid}',
           '-parallel-testing-enabled', 'NO'] + [f'-only-testing:SenkoUITests/StoreTourUITests/{x}' for x in only]
    with open(log, 'a') as fh:
        subprocess.run(cmd, env=env, stdout=fh, stderr=subprocess.STDOUT, timeout=480)
    stop.set(); t.join()
    return sorted(set(re.findall(r"StoreTourUITests (test\dHome|test\d\w+)\]' passed", open(log).read())))

if family != 'duo-open':
    ensure_app()
(B / 'logs').mkdir(exist_ok=True)
for lang in langs:
    free = shutil.disk_usage('/').free / 2**30
    if free < 7: raise SystemExit(f'STOP low disk {free:.1f} GB before {lang}')
    subprocess.run(['python3', str(W / 'scripts/design/ios_duo_campaign.py'), '--device', udid, '--language', lang, '--locale', LOCALES[lang],
                    '--fixtures', str(B / 'langs' / lang), '--seed', *(['--live'] if family == 'duo-open' else [])], check=True, capture_output=True)
    log = B / 'logs' / f'{family}-{lang}.log'; log.unlink(missing_ok=True)
    remaining = list(SCENES)
    for attempt in range(3):
        try: passed = tour(lang, remaining, log)
        except subprocess.TimeoutExpired: passed = re.findall(r"StoreTourUITests (test\d\w+)\]' passed", open(log).read())
        remaining = [t for t in SCENES if t not in passed]
        if not remaining: break
    base = W / 'docs/design/store-screenshots/sources'
    target = base / family / 'captures' / lang if family.startswith('duo-') else base / 'production/captures' / family / lang
    target.mkdir(parents=True, exist_ok=True)
    for f in (B / 'cap' / family / lang).glob('*.png'): shutil.copy2(f, target / f.name)
    print(f'{family} {lang}: {len(SCENES)-len(remaining)}/{len(SCENES)} failed={remaining}', flush=True)
