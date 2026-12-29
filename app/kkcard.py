# -*- coding: utf-8 -*-
"""コイカツのカードPNGを読む部品（読み取り専用）。追加の部品なしで動くよう、MessagePackとLZ4の読み取りもここに書いてある"""
import struct

class Ext:
    def __init__(s, t, d): s.t, s.d = t, d

def lz4(b, size):
    """LZ4のブロック形式を展開する"""
    o = bytearray(); i = 0; n = len(b)
    while i < n:
        t = b[i]; i += 1; l = t >> 4
        if l == 15:
            while True:
                c = b[i]; i += 1; l += c
                if c != 255: break
        o += b[i:i+l]; i += l
        if i >= n: break
        d = b[i] | b[i+1] << 8; i += 2; m = t & 15
        if m == 15:
            while True:
                c = b[i]; i += 1; m += c
                if c != 255: break
        m += 4; p = len(o) - d
        for k in range(m): o.append(o[p+k])
    if len(o) != size: raise ValueError('LZ4の展開後の長さが合わない')
    return bytes(o)

def unpack(b, o=0):
    """MessagePackを1つ読む。返り値: (値, 次の位置)"""
    c = b[o]; o += 1
    if c < 0x80: return c, o
    if c >= 0xe0: return c - 256, o
    if c < 0x90: return _map(b, o, c & 15)
    if c < 0xa0: return _arr(b, o, c & 15)
    if c < 0xc0: n = c & 31; return b[o:o+n].decode('utf8', 'replace'), o + n
    if c == 0xc0: return None, o
    if c == 0xc2: return False, o
    if c == 0xc3: return True, o
    f = {0xca: '>f', 0xcb: '>d', 0xcc: '>B', 0xcd: '>H', 0xce: '>I', 0xcf: '>Q', 0xd0: '>b', 0xd1: '>h', 0xd2: '>i', 0xd3: '>q'}.get(c)
    if f: return struct.unpack_from(f, b, o)[0], o + struct.calcsize(f)
    def ln(k): return int.from_bytes(b[o:o+k], 'big'), o + k
    if c in (0xc4, 0xc5, 0xc6): n, o = ln(1 << c - 0xc4); return bytes(b[o:o+n]), o + n
    if c in (0xd9, 0xda, 0xdb): n, o = ln(1 << c - 0xd9); return b[o:o+n].decode('utf8', 'replace'), o + n
    if c in (0xdc, 0xdd): n, o = ln(2 << c - 0xdc); return _arr(b, o, n)
    if c in (0xde, 0xdf): n, o = ln(2 << c - 0xde); return _map(b, o, n)
    if 0xd4 <= c <= 0xd8: n = 1 << c - 0xd4; return _ext(b[o], b[o+1:o+1+n]), o + 1 + n
    if c in (0xc7, 0xc8, 0xc9): n, o = ln(1 << c - 0xc7); return _ext(b[o], b[o+1:o+1+n]), o + 1 + n
    raise ValueError('MessagePackとして読めない %02x' % c)

def _ext(t, d):
    if t == 99:  # MessagePack-CSharp のLZ4圧縮
        n, o = unpack(d); return unpack(lz4(d[o:], n))[0]
    return Ext(t, bytes(d))
def _arr(b, o, n):
    r = []
    for _ in range(n): v, o = unpack(b, o); r.append(v)
    return r, o
def _map(b, o, n):
    r = {}
    for _ in range(n):
        k, o = unpack(b, o); v, o = unpack(b, o); r[k if not isinstance(k, (list, dict)) else str(k)] = v
    return r, o
def mp(b): return unpack(b)[0]

def _str(b, o):
    n = k = 0
    while True:
        c = b[o]; o += 1; n |= (c & 127) << k; k += 7
        if c < 128: break
    return b[o:o+n].decode('utf8'), o + n
def chunks(b, n, o=0):
    r = []
    for _ in range(n): l, = struct.unpack_from('<i', b, o); o += 4; r.append(b[o:o+l]); o += l
    return r, o

def read(path):
    """返り値: dict。marker, version, face, body, hair, coords[], param, ex(拡張データ: 名前->[版, 中身])"""
    b = open(path, 'rb').read(); o = 8
    while True:
        l, = struct.unpack_from('>I', b, o); t = b[o+4:o+8]; o += 12 + l
        if t == b'IEND': break
    if o >= len(b): raise ValueError('キャラのデータが入っていないPNG')
    o += 4; mk, o = _str(b, o); ver, o = _str(b, o)
    if 'KoiKatuChara' not in mk: raise ValueError('キャラカードではない: ' + mk)
    l, = struct.unpack_from('<i', b, o); o += 4 + l
    l, = struct.unpack_from('<i', b, o); o += 4; hd = mp(b[o:o+l]); o += l + 8
    B = {i['name']: b[o+i['pos']:o+i['pos']+i['size']] for i in hd['lstInfo']}
    R = {'marker': mk, 'version': ver, 'blocks': {i['name']: i['version'] for i in hd['lstInfo']}}
    (f, bd, h), _ = chunks(B['Custom'], 3); R['face'], R['body'], R['hair'] = mp(f), mp(bd), mp(h)
    R['param'] = mp(B['Parameter']); R['ex'] = mp(B['KKEx']) if B.get('KKEx') else {}
    R['coords'] = []
    for c in mp(B['Coordinate']):
        (cl, ac), _ = chunks(c, 2); R['coords'].append({'clothes': mp(cl), 'accessory': mp(ac)})
    return R

def skip(b, o):
    """MessagePackの1つ分を、中身を作らずに読み飛ばす。返り値: 次の位置"""
    n = 1
    while n:
        n -= 1; c = b[o]; o += 1
        if c < 0x80 or c >= 0xe0 or c in (0xc0, 0xc2, 0xc3): continue
        if c < 0x90: n += 2 * (c & 15)
        elif c < 0xa0: n += c & 15
        elif c < 0xc0: o += c & 31
        elif c in (0xc4, 0xc5, 0xc6, 0xd9, 0xda, 0xdb): k = 1 << (c - 0xc4 if c < 0xd0 else c - 0xd9); o += k + int.from_bytes(b[o:o+k], 'big')
        elif c in (0xc7, 0xc8, 0xc9): k = 1 << c - 0xc7; o += k + 1 + int.from_bytes(b[o:o+k], 'big')
        elif 0xd4 <= c <= 0xd8: o += 1 + (1 << c - 0xd4)
        elif c in (0xdc, 0xdd): k = 2 << c - 0xdc; n += int.from_bytes(b[o:o+k], 'big'); o += k
        elif c in (0xde, 0xdf): k = 2 << c - 0xde; n += 2 * int.from_bytes(b[o:o+k], 'big'); o += k
        else: o += {0xca: 4, 0xcb: 8, 0xcc: 1, 0xcd: 2, 0xce: 4, 0xcf: 8, 0xd0: 1, 0xd1: 2, 0xd2: 4, 0xd3: 8}[c]
    return o

def readface(path, want):
    """顔の集計用の軽い読み方。大きい画像データは読み飛ばす。返り値: marker, face, body, param, ex(wantの分だけ), pic(カードに入っている顔写真の位置と長さ)"""
    import mmap
    with open(path, 'rb') as f, mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ) as b:
        if b[:8] != b'\x89PNG\r\n\x1a\n': raise ValueError('PNGではない')
        o = 8
        while True:
            l, = struct.unpack_from('>I', b, o); t = b[o+4:o+8]; o += 12 + l
            if t == b'IEND': break
        if o + 8 >= len(b): raise ValueError('キャラのデータが入っていないPNG')
        o += 4; mk, o = _str(b, o)
        if 'KoiKatuChara' not in mk: raise ValueError('キャラカードではない: ' + mk[:30])
        _, o = _str(b, o); l, = struct.unpack_from('<i', b, o); pic = (o + 4, l); o += 4 + l
        l, = struct.unpack_from('<i', b, o); o += 4; hd = mp(b[o:o+l]); o += l + 8; P = {i['name']: (o + i['pos'], i['size']) for i in hd['lstInfo']}
        p, _ = P['Custom']; l, = struct.unpack_from('<i', b, p); face = mp(b[p+4:p+4+l]); p += 4 + l; l, = struct.unpack_from('<i', b, p); body = mp(b[p+4:p+4+l]); p, n = P['Parameter']; par = mp(b[p:p+n]); ex = {}
        if P.get('KKEx', (0, 0))[1]:
            p = P['KKEx'][0]; c = b[p]; p += 1
            if c & 0xf0 == 0x80: n = c & 15
            else: k = 2 << c - 0xde; n = int.from_bytes(b[p:p+k], 'big'); p += k
            for _ in range(n):
                k, p = unpack(b, p)
                if k in want: ex[k], p = unpack(b, p)
                else: p = skip(b, p)
        return {'marker': mk, 'face': face, 'body': body, 'param': par, 'ex': ex, 'pic': pic}
