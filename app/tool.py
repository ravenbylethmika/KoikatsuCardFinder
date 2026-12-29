# -*- coding: utf-8 -*-
"""カード検索と移植。カードを1枚渡すと、手元のカードから近い順に並べ、選んだカードの数値を写した新しいカードを作る。
画面はブラウザで開くが、このPCの中だけで動く（127.0.0.1）。元のカードは読むだけ。書くのは出力先（配布版は data）の中だけ"""
import os, sys, json, time, hashlib, secrets, threading, subprocess, webbrowser, argparse, io, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from concurrent.futures import ProcessPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE if os.path.exists(os.path.join(HERE, 'kkcard.py')) else os.path.dirname(HERE)); sys.dont_write_bytecode = True
import kkcard, kkbone as kb, kkmods
RES = 'com.bepis.sideloader.universalautoresolver'; ABMX = 'KKABMPlugin.ABMData'; UNC = 'com.deathweasel.bepinex.uncensorselector'; FORMAT = 2; VERSION = '0.2.0'
FS = '顔全体の横幅 顔上部の前後 顔上部の上下 顔上部の大きさ 顔下部の前後 顔下部の横幅 あご下部の上下 あご下部の奥行き あごの上下 あごの幅 あごの前後 あご先の上下 あご先の前後 あご先の幅 頬骨の幅 頬骨の前後 頬の幅 頬の前後 頬の上下 眉の上下 眉の左右 眉の角度 眉の内側の形 眉の外側の形 上まぶた1 上まぶた2 上まぶた3 下まぶた1 下まぶた2 下まぶた3 目の上下 目の左右 目の前後 目の角度 目の縦幅 目の横幅 目頭の左右 目尻の上下 鼻先の高さ 鼻の上下 鼻筋の高さ 口の上下 口の横幅 口の前後 上唇の形 下唇の形 口角の形 耳の大きさ 耳の角度Y 耳の角度Z 耳上部の形 耳下部の形'.split()
BS = kb.SL if isinstance(kb.SL, (list, tuple)) else kb.SL.split()
ITEMS = {'chest1': ('Chest1', range(4, 11), ()), 'chest2': ('Chest2', (), ()), 'nip': ('Nipples', range(11, 14), ()), 'upper': ('UpperBody', [2, 3, *range(14, 26), *range(37, 44)], ()), 'lower': ('LowerBody', range(26, 37), ()), 'tex': ('OverTex1', (), ()),
         'height': ('Height', [0], ()), 'head': ('HeadSize', [1], ()), 'outline': ('Outline', (), range(0, 19)), 'eyes': ('Eyes', (), range(19, 38)), 'nose': ('NoseMouth', (), range(38, 47)), 'ears': ('Ears', (), range(47, 52)), 'fingers': ('Fingers', (), ()), 'hips': ('Hips', (), ())}
def hidden(o):
    """顔・体・髪の中に、書き直すと消える追加データ（ExtendedSaveData）が入っているか"""
    if isinstance(o, dict): return bool(o.get('ExtendedSaveData')) or any(hidden(v) for v in o.values())
    return isinstance(o, list) and any(map(hidden, o))

def load(p):
    """カード1枚から、比べるのに使う値だけを取り出す"""
    try:
        st = os.stat(p); r = kkcard.readface(p, (RES, ABMX, UNC)); f, b = r['face'], r['body']; g = (None, f['headId'])
        for x in ((r['ex'].get(RES) or [0, None])[1] or {}).get('info') or []:
            v = kkcard.mp(x)
            if v['Property'] == 'ChaFileFace.headId': g = (v['ModID'], v['Slot'])
        M, _ = kb.mods(r); B = {k: [list(x) if isinstance(x, tuple) else x for x in v[0]] for k, v in M.items() if v and v[0] != kb.ID}
        ft, _ = kb.features(M, 0); u = ((r['ex'].get(UNC) or [0, None])[1] or {}).get('BodyGUID') or ''
        nm = ' '.join(x for x in (r['param'].get('lastname'), r['param'].get('firstname')) if x and x.strip())
        return {'p': p, 't': st.st_mtime, 'z': st.st_size, 'name': nm or os.path.splitext(os.path.basename(p))[0], 'sun': 'Sun' in r['marker'], 'head': list(g), 'mesh': u, 'F': f['shapeValueFace'], 'S': b['shapeValueBody'], 'B': B, 'ft': ft, 'h': kb.height(r, M, 0), 'multi': any(len(set(v)) > 1 for v in M.values())}
    except Exception as e:
        try: st = os.stat(p); return {'p': p, 't': st.st_mtime, 'z': st.st_size, 'err': str(e)[:120]}
        except OSError: return {'p': p, 't': 0, 'z': 0, 'err': str(e)[:120]}

ONE, ZERO = [1., 1., 1.], [0., 0., 0.]
def bd(a, b):
    """骨の調整1つの差（倍率・長さ・位置。位置は5cmを1と数える）"""
    a, b = a or (ONE, 1., ZERO), b or (ONE, 1., ZERO)
    return max(max(abs(i - j) for i, j in zip(a[0], b[0])), abs(a[1] - b[1]), 20 * max(abs(i - j) for i, j in zip(a[2], b[2])))
def l2(a, b): return sum((x - y) ** 2 for x, y in zip(a, b)) ** .5
def is_outline(k): return k.startswith(('cf_J_Face', 'cf_J_Chin', 'cf_J_Cheek'))
def is_face(k): return k.startswith('cf_J_')
def is_body(k): return k.startswith(('cf_s_', 'cf_d_', 'cf_j_')) and not k.startswith(('cf_d_sk_', 'cf_s_head')) and not k.endswith('_R')
def dist(m, x, y):
    if m in ('outline', 'face'):
        f = is_outline if m == 'outline' else is_face; n = 19 if m == 'outline' else 52
        return l2(x['F'][:n], y['F'][:n]) + max([bd(x['B'].get(k), y['B'].get(k)) for k in x['B'].keys() | y['B'].keys() if f(k)] or [0])
    if m == 'bone': return max(abs(a - b) / max(abs(a), 1e-6) for a, b in zip(x['ft'], y['ft'])) * 100
    return (l2(x['S'][2:], y['S'][2:]) ** 2 + sum(bd(x['B'].get(k), y['B'].get(k)) ** 2 for k in x['B'].keys() | y['B'].keys() if is_body(k))) ** .5

def check(g):
    """ゲームのフォルダとして使えるか。使えなければ理由を返す"""
    if not g or not os.path.isdir(g): return 'フォルダが見つかりません'
    if not os.path.exists(os.path.join(g, 'Koikatu_Data', 'Managed', 'Assembly-CSharp.dll')):
        return 'Koikatu.exe のあるフォルダを指定してください（コイカツサンシャインとSteam版には対応していません）'
    return '' if os.path.isdir(os.path.join(g, 'UserData', 'chara', 'female')) else 'UserData\\chara\\female がありません'
def detect():
    import winreg
    for n in ('INSTALLDIR', 'INSTALLDIR_HFP'):
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r'Software\illusion\koikatu\koikatu') as k: g = str(winreg.QueryValueEx(k, n)[0])
            if not check(g): return os.path.normpath(g)
        except OSError: pass
    return r'C:\illusion\Koikatu' if not check(r'C:\illusion\Koikatu') else ''

DIRS = {'ja': ('作ったカード', '受け取ったカード', '控え'), 'en': ('Created cards', 'Received cards', 'Cache')}
def syslang():
    import ctypes
    return 'ja' if ctypes.windll.kernel32.GetUserDefaultUILanguage() & 0x3ff == 0x11 else 'en'

class App:
    def __init__(s, game, out, index=None):
        s.out = out; s.mk = threading.Lock(); s.up = threading.Lock(); s.C = {}; s.ids = {}; s.names = {}; s.lib = []; s.bad = 0; s.last = ''; s.R = None; s.ready = False; s.text = ''
        try: s.set = json.load(open(os.path.join(out, 'settings.json'), encoding='utf8'))
        except (OSError, ValueError): s.set = {}
        s.lang = s.set.get('lang') if s.set.get('lang') in DIRS else syslang()
        # 保存先の名前は最初に作った言語のまま使う（途中で言語を変えても、作ったカードが2か所に分かれない）
        s.D = [os.path.join(out, d) for d in DIRS[next((k for k in DIRS if os.path.isdir(os.path.join(out, DIRS[k][0]))), s.lang)]]
        for d in s.D: os.makedirs(d, exist_ok=True)
        s.idx = index or s.D[2]
        g = game or s.set.get('game') or ''; s.game = '' if check(g) else g
        if not s.game and not game: s.game = detect()
        s.base = os.path.join(s.game, 'UserData', 'chara', 'female')
    def save(s, **k):
        s.set.update(k); q = os.path.join(s.out, 'settings.json')
        with open(q + '.tmp', 'w', encoding='utf8') as f: json.dump(s.set, f, ensure_ascii=False, indent=1)
        os.replace(q + '.tmp', q)
    def setgame(s, g):
        g = os.path.normpath(g.strip().strip('"')); g = os.path.dirname(g) if g.lower().endswith('.exe') else g; e = check(g)
        if e: raise ValueError(e)
        if s.game and not (s.ready and s.R): raise ValueError('読み込みが終わってから変えてください')
        s.save(game=g); s.game = g; s.base = os.path.join(g, 'UserData', 'chara', 'female'); s.ready = False; s.R = None; s.names = {}; s.C = {}; s.lib = []; s.start()
    def start(s): threading.Thread(target=s.load, daemon=True).start()
    def load(s):
        """画面を先に出し、裏でカードとMODを読む"""
        try:
            with s.up: s.refresh()
            s.ready = True
        except Exception as e: s.text = 'カードを読めませんでした: %s' % e; return
        s.text = 'MODの名前を読んでいます'
        try: R = kkmods.Resolver(s.game, s.idx)
        except Exception as e: R = kkmods.Resolver.__new__(kkmods.Resolver); R.bodies = {}; R.find = lambda g, n, c: ('', None, ''); print('MODの名前は出せません:', e, flush=True)
        s.names = {}; s.R = R; s.text = ''
    def fav(s): return s.set.get('favorites') or []
    def add(s, c):
        i = s.ids.setdefault(os.path.normcase(c['p']), 'c%d' % len(s.ids)); c['id'] = i; s.C[i] = c; return c
    def refresh(s):
        """カードの一覧を読み直す。変わっていないカードは控えを使う"""
        q = os.path.join(s.D[2], 'カードの値.json'); old = {}
        try:
            d = json.load(open(q, encoding='utf8'))
            if d['format'] == FORMAT: old = {c['p']: c for c in d['cards']}
        except (OSError, ValueError, KeyError): pass
        L, todo = [], []
        for r, ds, fs in os.walk(s.base):
            if r == s.base: ds[:] = [d for d in ds if d != '_autosave']
            for x in sorted(fs):
                if not x.lower().endswith('.png'): continue
                p = os.path.join(r, x); st = os.stat(p); c = old.get(p)
                if c and c['t'] == st.st_mtime and c['z'] == st.st_size: L.append(c)
                else: todo.append(p)
        if len(todo) > 40:
            with ProcessPoolExecutor(min(8, os.cpu_count() or 2)) as ex:
                for i, c in enumerate(ex.map(load, todo, chunksize=16), 1): L.append(c); s.text = 'カードを読んでいます %d / %d' % (i, len(todo))
        else: L += map(load, todo)
        if todo or len(L) != len(old):
            with open(q + '.tmp', 'w', encoding='utf8') as f: json.dump({'format': FORMAT, 'cards': L}, f, ensure_ascii=False)
            os.replace(q + '.tmp', q)
        s.C = {i: c for i, c in s.C.items() if not c.get('lib')}; s.lib = []
        for c in L:
            if 'err' in c: continue
            c = dict(c, lib=True, d=os.path.relpath(os.path.dirname(c['p']), s.base)); s.lib.append(s.add(c))
        s.bad = sum('err' in c for c in L); return len(todo)
    def headname(s, h):
        k = tuple(h)
        if h[0] is not None and s.R is None: return h[0]
        if k not in s.names:
            if h[0] is None: s.names[k] = 'ゲーム標準 番号%s' % h[1]
            else: st, d, n = s.R.find(h[0], h[1], 100); s.names[k] = (n or (d or {}).get('name') or h[0]) + ('（今のmodsに無い）' if st.startswith('ない') else '')
        return s.names[k]
    def meshname(s, g):
        if s.R is None: return g or '標準'
        return (s.R.bodies[g].get('name') or g) if g in s.R.bodies else g + '（今のmodsに無い）' if g else '標準'
    def info(s, c, **k):
        return {'id': c['id'], 'name': c['name'], 'file': os.path.basename(c['p']), 'path': c['p'], 'dir': c.get('d', os.path.basename(s.D[1])), 'head': s.headname(c['head']), 'mesh': s.meshname(c['mesh']), 'h': round(c['h'], 3), 'sun': c['sun'], 'multi': c['multi'], **k}
    def receive(s, name, b):
        if not s.ready: raise ValueError('ゲームの場所を設定してください' if not s.game else 'まだカードを読んでいます。終わってから入れてください')
        name = os.path.basename(name.replace('\\', '/')) or 'card.png'; name = ''.join('_' if ch in '<>:"/\\|?*' or ord(ch) < 32 else ch for ch in name)[-120:]
        for c in s.lib:   # 手元のカードなら、そのカードをそのまま使う
            if c['z'] == len(b) and os.path.exists(c['p']):
                with open(c['p'], 'rb') as f:
                    if f.read() == b: return s.info(c)
        p = os.path.join(s.D[1], hashlib.sha256(b).hexdigest()[:8] + '_' + name)
        if not os.path.exists(p):
            if not b.startswith(b'\x89PNG'): raise ValueError('PNGのカードを入れてください')
            with open(p, 'wb') as f: f.write(b)
        c = load(p)
        if 'err' in c: raise ValueError('カードとして読めません: ' + c['err'])
        return s.info(s.add(c))
    def search(s, q):
        x = s.C[q['id']]; m = q['mode']; fo = q.get('folder', ''); L = []
        if m not in ('outline', 'face', 'bone', 'body'): raise ValueError('比べ方が正しくありません')
        for c in s.lib:
            t = c['d'].split(os.sep)[0]
            if c is x or fo == '*' and t not in s.fav() or fo not in ('', '*') and t != fo: continue
            if m in ('outline', 'face') and c['head'] != x['head']: continue
            L.append((dist(m, x, c), c))
        L.sort(key=lambda t: t[0]); G = []; eps = .1 if m == 'bone' else .02
        for d, c in L:   # 比べた値が同じカードは1つにまとめる
            g = next((g for g in G if abs(d - g[0]) <= eps and dist(m, g[1], c) < eps), None)
            if g: g[2].append(c); continue
            if len(G) == 60: break
            G.append([d, c, []])
        return {'total': len(L), 'rows': [s.info(c, d=round(d, 3), same=len(o), samelist=[z['name'] + ' (' + z['d'] + ')' for z in o[:12]]) for d, c, o in G]}
    def diff(s, q):
        a, b = s.C[q['a']], s.C[q['b']]; R = []
        for k, (_, bi, fi) in ITEMS.items():
            for i in bi: R.append([k, BS[i], a['S'][i], b['S'][i]])
            for i in fi: R.append([k, FS[i], a['F'][i], b['F'][i]])
        return {'rows': [[k, n, round(x * 100), round(y * 100)] for k, n, x, y in R if abs(x - y) >= .005], 'samehead': a['head'] == b['head'], 'samemesh': a['mesh'] == b['mesh']}
    def make(s, q):
        a, b = s.C[q['a']], s.C[q['b']]; sw = ['-' + ITEMS[k][0] for k in q['items']]
        if not sw: raise ValueError('写す項目を選んでください')
        if a is b: raise ValueError('AとBが同じカードです')
        if a['sun']: raise ValueError('サンシャイン用のカードはAに使えません（Bには使えます）。コイカツ本体の読み込みで確認できないためです')
        r = kkcard.read(a['p'])
        if hidden([r['face'], r['body'], r['hair']]): raise ValueError('このAカードには、書き直すと消える追加データが入っているため中止しました')
        with s.mk:
            d = s.D[0]; st = os.path.splitext(os.path.basename(a['p']))[0]
            if not a.get('lib') and st[8:9] == '_': st = st[9:]
            n = 1; p = os.path.join(d, st + '+.png')
            while os.path.exists(p): n += 1; p = os.path.join(d, '%s+%d.png' % (st, n))
            r = subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', os.path.join(HERE, 'transfer.ps1'), '-BaseCard', a['p'], '-DonorCard', b['p'], '-OutputCard', p, '-GameRoot', s.game, *sw], capture_output=True, timeout=180, creationflags=0x08000000)
            t = r.stdout.decode('utf8', 'replace').strip()
            if r.returncode or not os.path.exists(p): raise ValueError(next((l for l in t.split('\n') if l.startswith('エラー')), t or r.stderr.decode('oem', 'replace'))[:600])
            s.last = p; c = load(p); return {'path': p, 'log': t, 'card': s.info(s.add(c))}
    def thumb(s, c):
        q = os.path.join(s.D[2], '絵', hashlib.md5(('%s|%s|%s' % (c['p'], c['t'], c['z'])).encode()).hexdigest() + '.jpg')
        if not os.path.exists(q):
            from PIL import Image
            os.makedirs(os.path.dirname(q), exist_ok=True); im = Image.open(c['p'], formats=['PNG']).convert('RGB'); im.thumbnail((300, 420)); f = io.BytesIO(); im.save(f, 'JPEG', quality=84); t = q + '.%s.tmp' % threading.get_ident()
            with open(t, 'wb') as o: o.write(f.getvalue())
            os.replace(t, q)
        return open(q, 'rb').read()

def page(lang):
    b = open(os.path.join(HERE, 'index.html'), encoding='utf8').read()
    if lang != 'en': return b.encode('utf8')
    d = json.dumps(json.load(open(os.path.join(HERE, 'en.json'), encoding='utf8')), ensure_ascii=False).replace('<', '\\u003c')
    return b.replace('<html lang="ja">', '<html lang="en">', 1).replace('/*EN*/null', d, 1).encode('utf8')

def serve(app, port):
    tok = secrets.token_urlsafe(18)
    class H(BaseHTTPRequestHandler):
        def log_message(s, *a): pass
        def out(s, b, t='application/json; charset=utf-8', code=200, cache=False):
            b = b if isinstance(b, bytes) else json.dumps(b, ensure_ascii=False).encode('utf8')
            s.send_response(code); s.send_header('Content-Type', t); s.send_header('Content-Length', str(len(b))); s.send_header('Cache-Control', 'private, max-age=3600' if cache else 'no-store'); s.send_header('X-Content-Type-Options', 'nosniff'); s.end_headers(); s.wfile.write(b)
        def ok(s, q): return s.headers.get('Host') == '127.0.0.1:%d' % s.server.server_port and secrets.compare_digest((s.headers.get('X-Key') or q.get('k', [''])[0]).encode(), tok.encode())
        def do_GET(s):
            u = urllib.parse.urlsplit(s.path); q = urllib.parse.parse_qs(u.query)
            if not s.ok(q): return s.out(b'NG', 'text/plain', 403)
            try:
                if u.path == '/': return s.out(page(app.lang), 'text/html; charset=utf-8')
                if u.path == '/img': return s.out(app.thumb(app.C[q['id'][0]]), 'image/jpeg', cache=True)
                s.out(b'', 'text/plain', 404)
            except (ConnectionError): pass
            except Exception as e: s.out(str(e).encode('utf8'), 'text/plain; charset=utf-8', 500)
        def do_POST(s):
            u = urllib.parse.urlsplit(s.path); q = urllib.parse.parse_qs(u.query); n = int(s.headers.get('Content-Length') or 0)
            if not s.ok({}) or n > 200 << 20: s.close_connection = True; return s.out({'error': '受け付けられません'}, code=403)
            b = s.rfile.read(n)
            try:
                if u.path == '/up': r = app.receive(q['name'][0], b)
                else:
                    j = json.loads(b or b'{}')
                    if u.path == '/state': r = {'ready': app.ready, 'names': app.R is not None, 'text': app.text, 'game': app.game, 'fav': app.fav(), 'version': VERSION, 'n': len(app.lib), 'bad': app.bad, 'folders': sorted({c['d'].split(os.sep)[0] for c in app.lib}), 'out': app.D[0]}
                    elif u.path == '/refresh':
                        with app.up: r = {'read': app.refresh(), 'n': len(app.lib)}
                    elif u.path == '/game': app.setgame(j['path']); r = {}
                    elif u.path == '/lang':
                        if j['lang'] not in DIRS: raise ValueError('言語の指定が正しくありません')
                        app.save(lang=j['lang']); app.lang = j['lang']; r = {}
                    elif u.path == '/fav': app.save(favorites=[str(x) for x in j['list']]); r = {}
                    elif u.path == '/info': r = app.info(app.C[j['id']])
                    elif u.path == '/search': r = app.search(j)
                    elif u.path == '/diff': r = app.diff(j)
                    elif u.path == '/make': r = app.make(j)
                    elif u.path == '/reveal':
                        p = app.C[j['id']]['p']
                        if not os.path.exists(p): raise ValueError('カードが見つかりません。移動したなら「カードを読み直す」を押してください')
                        subprocess.Popen('explorer /select,"%s"' % os.path.normpath(p)); r = {'path': p}
                    elif u.path == '/open': subprocess.Popen('explorer /select,"%s"' % app.last if app.last and os.path.exists(app.last) else ['explorer', app.D[0]]); r = {}
                    else: return s.out({'error': 'ありません'}, code=404)
                s.out(r)
            except ConnectionError: pass
            except KeyError: s.out({'error': 'カードの情報が古くなっています。もう一度カードを入れてください'}, code=400)
            except Exception as e: s.out({'error': str(e)}, code=400)
    v = ThreadingHTTPServer(('127.0.0.1', port), H); return v, 'http://127.0.0.1:%d/?k=%s' % (v.server_port, tok)

def main():
    try: L = json.load(open(os.path.join(HERE, 'local.json'), encoding='utf8'))   # 作者のPC用の置き場所。配布版には無い
    except (OSError, ValueError): L = {}
    P = lambda k, d: os.path.normpath(os.path.join(HERE, L[k])) if k in L else d
    a = argparse.ArgumentParser(); a.add_argument('--game', default=''); a.add_argument('--out', default=P('out', os.path.join(os.path.dirname(HERE), 'data'))); a.add_argument('--port', type=int, default=0); a.add_argument('--no-browser', action='store_true'); a = a.parse_args(); sys.stdout.reconfigure(encoding='utf8')
    app = App(a.game, os.path.abspath(a.out), P('index', None)); v, url = serve(app, a.port)
    if app.game: app.start()
    print(('Card Finder & Transfer %s\nUse the page in your browser. Close this window to quit.\n%s' if app.lang == 'en' else 'カード検索と移植 %s\nブラウザの画面で使ってください。この黒い画面を閉じると終わります。\n%s') % (VERSION, url), flush=True)
    if not a.no_browser: webbrowser.open(url)
    try: v.serve_forever()
    except KeyboardInterrupt: pass
if __name__ == '__main__': main()
