# -*- coding: utf-8 -*-
"""カードの骨の調整値（ABMX＝骨ごとに大きさや長さを変えるプラグインのデータ）から、立った姿勢の骨の寸法を計算する部品。
もとの骨の位置は、調整なしの体の実測値（2026-12-29）。倍率は掛け算、長さは位置に掛け、位置は足す（KKABMX 5.0.6 の処理と実測で確認）"""
import kkcard
ID = ((1., 1., 1.), 1., (0., 0., 0.), (0., 0., 0.))
SL = '身長 頭 首幅 首奥 胸サイズ 胸上下 胸左右開き 胸左右 胸角度 胸尖り 胸形状 乳輪 乳首太さ 乳首立ち 肩まわり幅 肩まわり奥 胴上幅 胴上奥 胴下幅 胴下奥 ウエスト位置 おなか 腰上幅 腰上奥 腰下幅 腰下奥 尻 尻角度 もも上幅 もも上奥 もも下幅 もも下奥 ひざ下幅 ひざ下奥 ふくらはぎ 足首幅 足首奥 肩幅 肩奥 上腕幅 上腕奥 ひじ幅 ひじ奥 前腕'.split()
LEG = [('cf_j_hips', None), ('cf_j_waist01', (0, -.005, 0)), ('cf_j_waist02', (0, -.1353, -.0166)), ('cf_j_thigh00_', (-.083, -.025, 0)), ('cf_j_leg01_', (0, -.46, 0)), ('cf_j_leg03_', (0, -.435, 0)), ('cf_j_foot_', (0, -.05, -.01)), ('cf_j_toes_', (0, -.0074, .1071))]
ARM = [('cf_j_hips', None), ('cf_j_spine01', (0, .005, 0)), ('cf_j_spine02', (0, .09, -.0066)), ('cf_j_spine03', (0, .09, -.0102)), ('cf_d_shoulder_', (-.0156, .0847, -.007)), ('cf_j_shoulder_', (0, 0, 0)), ('cf_j_arm00_', (-.094, 0, 0)), ('cf_j_forearm01_', (-.253, 0, 0)), ('cf_j_hand_', (-.25, 0, 0))]
F = 'もも すね すね_ひざ90度 もも_股90度 足の高さ 足の長さ 股関節の横 腰から股まで 腰から肩まで 肩の横 上腕 前腕 手'.split()

def mods(card):
    """返り値: 骨の名前 -> 衣装ごとの値のリスト（1つなら全衣装共通）"""
    a = card['ex'].get('KKABMPlugin.ABMData'); r = {}
    if not a or not isinstance(a[1].get('boneData'), bytes): return r, (a[0] if a else None)
    for b in kkcard.mp(a[1]['boneData']) or []:
        if len(b) > 2 and isinstance(b[2], int) and b[2] > 1: continue   # アクセサリー側の骨
        r[b[0]] = [(tuple(m[0]), m[1], tuple(m[2]) if len(m) > 2 and m[2] else ID[2], tuple(m[3]) if len(m) > 3 and m[3] else ID[3]) if m else ID for m in b[1]]
    return r, a[0]

def get(M, n, c):
    """衣装cでの値。衣装別の値が足りない衣装は調整なし（プラグインの処理と、衣装別の値を持つカードの実測で確認）"""
    v = M.get(n)
    if not v: return ID
    return v[0] if len(v) == 1 else v[c] if c < len(v) else ID

def chain(M, c, B, e):
    """返り値: 骨の名前 -> (その骨だけの倍率, 親から見た位置, 上から掛けた倍率)"""
    S = (1., 1., 1.); R = {}
    for n, p in B:
        k = n + e if n.endswith('_') else n; s, l, o, _ = get(M, k, c); p = p or (0, 0, 0)
        q = tuple(x * l + y for x, y in zip(p, o)); w = tuple(x * y for x, y in zip(q, S)); S = tuple(x * y for x, y in zip(S, s)); R[n] = (s, q, S, w)
    return R

def features(M, c, e='L'):
    """身長を除いた寸法。脚の長さ（もも＋すね）を1とした比と、脚の長さそのもの（身長の倍率を掛ける前）"""
    L, A = chain(M, c, LEG, e), chain(M, c, ARM, e); d = lambda v: sum(x * x for x in v) ** .5
    th, sh = d(L['cf_j_leg01_'][3]), d(L['cf_j_leg03_'][3]); W = L['cf_j_waist02'][2]; T = L['cf_j_thigh00_']; K = L['cf_j_leg01_']; Ft = L['cf_j_foot_']
    bent = .435 * get(M, 'cf_j_leg03_' + e, c)[1] * K[0][1] * T[2][2]          # ひざを90度曲げると、ももの前後の倍率がすねの長さに効く
    hipb = .46 * get(M, 'cf_j_leg01_' + e, c)[1] * T[0][1] * W[2]
    toe = L['cf_j_toes_'][3]; hip = [L[n][3] for n in ('cf_j_waist01', 'cf_j_waist02', 'cf_j_thigh00_')]
    sp = [A[n][3] for n in ('cf_j_spine01', 'cf_j_spine02', 'cf_j_spine03', 'cf_d_shoulder_', 'cf_j_shoulder_', 'cf_j_arm00_')]
    v = [th, sh, bent, hipb, abs(Ft[3][1]) + .03 * Ft[2][1], abs(toe[2]) + .03 * L['cf_j_toes_'][2][2], abs(sum(h[0] for h in hip)), -sum(h[1] for h in hip), sum(h[1] for h in sp), abs(sum(h[0] for h in sp)), d(A['cf_j_forearm01_'][3]), d(A['cf_j_hand_'][3]), .18 * A['cf_j_hand_'][2][0]]
    n = th + sh; g = get(M, 'cf_n_height', c)[0]
    return [x / n for x in v], n * g[1]

def height(card, M, c): return (.84 + .16 * card['body']['shapeValueBody'][0]) * get(M, 'cf_n_height', c)[0][1]
