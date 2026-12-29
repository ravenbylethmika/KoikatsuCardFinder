# -*- coding: utf-8 -*-
"""mods フォルダのMODの索引を作る部品（読み取り専用）。変わっていないファイルは前回の控えを使う"""
import os, re, json, zipfile, csv, collections
FORMAT = 3   # 読み取り方を変えたら増やす（古い控えを使わないため）
from concurrent.futures import ThreadPoolExecutor

def scan(root):
    r = []
    def w(d):
        with os.scandir(d) as it:
            for e in it:
                if e.is_dir(): w(e.path)
                elif e.name.lower().endswith(('.zipmod', '.zip')):
                    s = e.stat(); r.append((e.path, s.st_size, int(s.st_mtime)))
    w(root); return r

def one(a):
    p, size, mt = a; d = {'p': p, 's': size, 't': mt, 'v': FORMAT}
    try:
        with zipfile.ZipFile(p) as z:
            n = [x for x in z.namelist() if x.lower() == 'manifest.xml']
            if not n: d['err'] = 'manifestなし'; return d
            b = z.read(n[0])
        t = b.decode('utf-16') if b[:2] in (b'\xff\xfe', b'\xfe\xff') else b.decode('utf-8-sig', 'replace')
        t = re.sub(r'<!--.*?-->', '', t, flags=re.S)
        def g(k):
            m = re.search(r'<%s>(.*?)</%s>' % (k, k), t, re.S); v = m.group(1).strip() if m else ''
            return v.replace('&amp;', '&').replace('&lt;', '<').replace('&gt;', '>')
        d.update(guid=g('guid'), name=g('name'), author=g('author'), ver=g('version'), game=[x.strip() for x in re.findall(r'<game>(.*?)</game>', t, re.S)])
        u = re.search(r'<KK_UncensorSelector>(.*?)</KK_UncensorSelector>', t, re.S)
        if u: d['body'] = re.findall(r'<body>.*?<guid>\s*(.*?)\s*</guid>', u.group(1), re.S)
        s = re.findall(r'<Shader\b[^>]*?\bName="([^"]+)"', t, re.S)
        if s: d['shader'] = s
        m = [dict(re.findall(r'(\w+)="([^"]*)"', x)) for x in re.findall(r'<info\b[^>]*>', t)]
        m = [[x.get('migrationType') or 'Migrate', x['guidOld'], x.get('idOld', ''), x.get('guidNew', ''), x.get('idNew', '')] for x in m if x.get('guidOld')]
        if m: d['mig'] = m   # 古いMODの名前・番号から、新しいものへの付け替え情報
    except Exception as e: d['err'] = repr(e)
    return d

def index(root, cache):
    old = {}
    if os.path.exists(cache): old = {(d['p'], d['s'], d['t']): d for d in json.load(open(cache, encoding='utf8')) if d.get('v') == FORMAT}
    f = scan(root); new = [a for a in f if a not in old]
    with ThreadPoolExecutor(12) as ex: got = {(d['p'], d['s'], d['t']): d for d in ex.map(one, new)}
    r = [old.get(a) or got[a] for a in f]
    json.dump(r, open(cache, 'w', encoding='utf8'), ensure_ascii=False)
    return r

def vkey(v): return [int(x) if x.isdigit() else 0 for x in re.findall(r'\d+', v or '')]
def usable(d): g = [x.lower() for x in d.get('game', []) if x]; return not g or any(x in ('koikatsu', 'koikatu', 'コイカツ') for x in g)
def lists(p):
    r = {}
    try:
        with zipfile.ZipFile(p) as z:
            for n in z.namelist():
                if re.match(r'abdata/list/characustom/.*\.csv$', n, re.I):
                    L = list(csv.reader(z.read(n).decode('utf-8-sig', 'replace').splitlines())); c = int(L[0][0]); h = L[3]; k = h.index('Name') if 'Name' in h else None
                    for q in L[4:]:
                        if q and q[0].strip().isdigit(): r[c, int(q[0])] = q[k] if k is not None and k < len(q) else ''
    except Exception as e: r['err'] = repr(e)
    return r

class Resolver:
    """カードが使う部品（GUID・番号・種類）が、今のmodsにあるかを調べる"""
    def __init__(self, game, out0, extra=()):
        idx = index(os.path.join(game, 'mods'), os.path.join(out0, 'MOD索引.json')); by = collections.defaultdict(list); mig = {}; bodies = {}; shader = {}
        for d in idx:
            if not d.get('guid'): continue
            by[d['guid']].append(d)
            if usable(d):
                for t, o, i, n, j in d.get('mig', []): mig.setdefault((o, int(i)) if i.isdigit() else (o, t), []).append((n, int(j) if j.isdigit() else None))
                for b in d.get('body', []): bodies[b] = d
                for s in d.get('shader', []): shader[s] = d
        best = {g: max(L, key=lambda d: (usable(d), vkey(d.get('ver')))) for g, L in by.items()}
        other = {}
        for i, r in enumerate(extra):
            if os.path.isdir(r):
                for d in index(r, os.path.join(out0, 'MOD索引_ほか%d.json' % (i + 1))):
                    if d.get('guid'): other.setdefault(d['guid'], []).append(d['p'])
        for g, L in by.items(): other.setdefault(g, []).extend(d['p'] for d in L if d is not best[g] )   # 同じGUIDの別の版（ゲームでは使われないほう）
        LS = {}
        def ls(p):
            if p not in LS: LS[p] = lists(p)
            return LS[p]
        def find(g, slot, cat):
            """返り値: (状態, MOD, 部品名)"""
            d = best.get(g)
            if d and usable(d) and (cat, slot) in ls(d['p']): return 'ある', d, ls(d['p'])[cat, slot]
            for n, j in mig.get((g, slot), []) + mig.get((g, 'MigrateAll'), []):
                t = best.get(n); q = slot if j is None else j
                if t and usable(t) and (cat, q) in ls(t['p']): return 'ある(新しい番号へ自動で付け替え)', t, ls(t['p'])[cat, q]
            if (g, 'StripAll') in mig: return 'ある(ゲーム標準の部品へ置き換え)', d, ''
            return ('ない' if d is None else 'ない(サンシャイン専用版だけある)' if not usable(d) else 'ない(MODはあるが、この部品が中に無い)'), d, ''
        self.best, self.other, self.bodies, self.shader, self.ls, self.find = best, other, bodies, shader, ls, find
