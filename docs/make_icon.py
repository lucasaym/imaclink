"""Icône iMacLink v2 : iMac 27" 2015 vu de face (cadre alu, vitre noire, menton, pied coudé)
et MacBook Pro au premier plan, sur fond violet → bleu.

    python3 make_icon.py AppIcon-1024.png
"""
import cairocffi as cairo, math, sys

def hexc(s, a=1.0):
    s = s.lstrip('#'); return (int(s[0:2], 16) / 255, int(s[2:4], 16) / 255, int(s[4:6], 16) / 255, a)

def squircle(ctx, x, y, w, h, n=5.0, steps=400):
    cx, cy, a, b = x + w / 2, y + h / 2, w / 2, h / 2
    for i in range(steps + 1):
        t = 2 * math.pi * i / steps
        ct, st = math.cos(t), math.sin(t)
        px = cx + a * math.copysign(abs(ct) ** (2 / n), ct)
        py = cy + b * math.copysign(abs(st) ** (2 / n), st)
        (ctx.move_to if i == 0 else ctx.line_to)(px, py)
    ctx.close_path()

def rrect(ctx, x0, y0, x1, y1, r):
    r = min(r, (x1 - x0) / 2, (y1 - y0) / 2)
    ctx.new_sub_path()
    ctx.arc(x1 - r, y0 + r, r, -math.pi / 2, 0)
    ctx.arc(x1 - r, y1 - r, r, 0, math.pi / 2)
    ctx.arc(x0 + r, y1 - r, r, math.pi / 2, math.pi)
    ctx.arc(x0 + r, y0 + r, r, math.pi, 3 * math.pi / 2)
    ctx.close_path()

def lin(x0, y0, x1, y1, stops):
    g = cairo.LinearGradient(x0, y0, x1, y1)
    for off, col in stops:
        g.add_color_stop_rgba(off, *(hexc(col) if isinstance(col, str) else col))
    return g

def background_pattern():
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, 1024, 1024)
    b = cairo.Context(surf)
    b.rectangle(0, 0, 1024, 1024)
    b.set_source(lin(150, 120, 880, 920, [(0, '#A273FF'), (0.55, '#6E5BFA'), (1, '#3A63F0')]))
    b.fill()
    hl = cairo.RadialGradient(300, 180, 20, 300, 180, 620)
    hl.add_color_stop_rgba(0, 1, 1, 1, 0.28); hl.add_color_stop_rgba(1, 1, 1, 1, 0)
    b.rectangle(0, 0, 1024, 1024); b.set_source(hl); b.fill()
    return cairo.SurfacePattern(surf)

def wallpaper(ctx, x0, y0, x1, y1):
    """Fond d'écran façon macOS : dégradé et deux vagues douces, plus la barre des menus."""
    w, h = x1 - x0, y1 - y0
    ctx.save()
    ctx.rectangle(x0, y0, w, h); ctx.clip()
    ctx.rectangle(x0, y0, w, h)
    ctx.set_source(lin(x0, y0, x1, y1, [(0, '#C9B6FF'), (0.5, '#8E7BFF'), (1, '#5B7CFF')])); ctx.fill()
    for k, (alpha, amp, off) in enumerate([(0.30, 0.16, 0.58), (0.22, 0.12, 0.74)]):
        ctx.move_to(x0, y0 + h * off)
        ctx.curve_to(x0 + w * 0.3, y0 + h * (off - amp), x0 + w * 0.65, y0 + h * (off + amp), x1, y0 + h * (off - amp * 0.4))
        ctx.line_to(x1, y1); ctx.line_to(x0, y1); ctx.close_path()
        ctx.set_source_rgba(*hexc('#3E2FB8' if k == 0 else '#2C4FD8', alpha)); ctx.fill()
    ctx.rectangle(x0, y0, w, max(2.0, h * 0.045))
    ctx.set_source_rgba(1, 1, 1, 0.35); ctx.fill()
    ctx.restore()

def window(ctx, x0, y0, x1, y1, r):
    """Petite fenêtre avec ses trois pastilles."""
    ctx.save()
    rrect(ctx, x0 + 2, y0 + 5, x1 + 2, y1 + 5, r); ctx.set_source_rgba(0.1, 0.05, 0.3, 0.18); ctx.fill()
    rrect(ctx, x0, y0, x1, y1, r); ctx.set_source_rgba(1, 1, 1, 0.96); ctx.fill()
    bar = (y1 - y0) * 0.17
    d = bar * 0.26
    for i, col in enumerate(['#FF5F57', '#FEBC2E', '#28C840']):
        ctx.arc(x0 + bar * 0.6 + i * d * 2.9, y0 + bar * 0.6, d, 0, 2 * math.pi)
        ctx.set_source_rgba(*hexc(col)); ctx.fill()
    for k, frac in enumerate([0.70, 0.52, 0.36]):
        yy = y0 + bar * 1.55 + k * bar * 0.95
        rrect(ctx, x0 + bar * 0.55, yy, x0 + bar * 0.55 + (x1 - x0) * frac, yy + bar * 0.42, bar * 0.21)
        ctx.set_source_rgba(*hexc('#7C6BFF', 0.45)); ctx.fill()
    ctx.restore()

def imac(ctx):
    # Géométrie (repère 1024) : écran 16:9 dans un cadre, menton, pied.
    X0, X1 = 346, 870           # largeur du boîtier
    Y0 = 222                    # haut du boîtier
    glassB = 490                # bas de la vitre noire
    Y1 = 558                    # bas du menton
    W = X1 - X0
    # Ombre douce du boîtier
    ctx.save()
    rrect(ctx, X0 + 4, Y0 + 14, X1 + 4, Y1 + 14, 26); ctx.set_source_rgba(0.12, 0.04, 0.35, 0.22); ctx.fill()
    ctx.restore()
    # Pied : col en aluminium puis pied coudé vers l'arrière
    nx0, nx1 = X0 + W * 0.355, X1 - W * 0.355
    ctx.rectangle(nx0, Y1 - 10, nx1 - nx0, 112)
    ctx.set_source(lin(nx0, 0, nx1, 0, [(0, '#C9CCD6'), (0.12, '#E9EBF0'), (0.5, '#F6F7FA'), (0.88, '#E4E6EC'), (1, '#BFC3CE')]))
    ctx.fill()
    # Ombre portée du menton sur le col
    ctx.rectangle(nx0, Y1, nx1 - nx0, 20)
    ctx.set_source(lin(0, Y1, 0, Y1 + 20, [(0, (0.25, 0.22, 0.4, 0.35)), (1, (0.25, 0.22, 0.4, 0))])); ctx.fill()
    # Coude : bande plus sombre, puis le pied vu par la tranche
    fy = Y1 + 96
    # Ombre au sol
    ctx.save()
    ctx.translate((nx0 + nx1) / 2, fy + 34); ctx.scale((nx1 - nx0) * 0.75, 12)
    sh = cairo.RadialGradient(0, 0, 0, 0, 0, 1)
    sh.add_color_stop_rgba(0, 0.12, 0.04, 0.35, 0.35); sh.add_color_stop_rgba(1, 0.12, 0.04, 0.35, 0)
    ctx.arc(0, 0, 1, 0, 2 * math.pi); ctx.set_source(sh); ctx.fill()
    ctx.restore()
    rrect(ctx, nx0 - 4, fy, nx1 + 4, fy + 30, 9)
    ctx.set_source(lin(0, fy, 0, fy + 30, [(0, '#AEB2BF'), (0.35, '#DADDE5'), (1, '#F3F4F8')])); ctx.fill()
    rrect(ctx, nx0 - 4, fy, nx1 + 4, fy + 30, 9)
    ctx.set_source_rgba(1, 1, 1, 0.6); ctx.set_line_width(1.5); ctx.stroke()
    # Boîtier (cadre alu)
    rrect(ctx, X0, Y0, X1, Y1, 24)
    ctx.set_source(lin(0, Y0, 0, Y1, [(0, '#FAFBFD'), (0.75, '#EEF0F4'), (1, '#DADDE5')])); ctx.fill()
    # Vitre noire
    gx0, gy0, gx1 = X0 + 9, Y0 + 9, X1 - 9
    ctx.save()
    rrect(ctx, X0, Y0, X1, Y1, 24); ctx.clip()
    ctx.rectangle(gx0, gy0, gx1 - gx0, glassB - gy0)
    ctx.set_source(lin(0, gy0, 0, glassB, [(0, '#1E1D26'), (1, '#121119')])); ctx.fill()
    ctx.restore()
    # Écran (dalle) dans la vitre
    sx0, sy0, sx1, sy1 = gx0 + 13, gy0 + 13, gx1 - 13, glassB - 13
    wallpaper(ctx, sx0, sy0, sx1, sy1)
    window(ctx, sx0 + (sx1 - sx0) * 0.40, sy0 + (sy1 - sy0) * 0.17, sx0 + (sx1 - sx0) * 0.90, sy0 + (sy1 - sy0) * 0.80, 12)
    # Reflet léger sur la vitre
    ctx.save()
    ctx.rectangle(gx0, gy0, gx1 - gx0, glassB - gy0); ctx.clip()
    ctx.move_to(gx0 + (gx1 - gx0) * 0.55, gy0); ctx.line_to(gx1, gy0); ctx.line_to(gx1, gy0 + 120); ctx.close_path()
    ctx.set_source_rgba(1, 1, 1, 0.06); ctx.fill()
    ctx.restore()
    # Caméra FaceTime
    ctx.arc((X0 + X1) / 2, gy0 + 6.5, 2.6, 0, 2 * math.pi); ctx.set_source_rgba(*hexc('#3A3946')); ctx.fill()
    # Liseré du menton
    ctx.rectangle(X0 + 1, glassB, W - 2, 1.5); ctx.set_source_rgba(0.55, 0.57, 0.66, 0.6); ctx.fill()

def laptop_outline(ctx):
    rrect(ctx, 168, 452, 492, 664, 22)
    ctx.new_sub_path()
    rrect(ctx, 126, 656, 534, 692, 14)

def laptop(ctx, bgpattern):
    # Découpe : on repeint le fond autour du portable pour le détacher de l'iMac.
    ctx.save()
    laptop_outline(ctx)
    ctx.set_line_width(30); ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    ctx.set_source(bgpattern); ctx.stroke()
    ctx.restore()
    # Ombre
    rrect(ctx, 130, 670, 538, 700, 15); ctx.set_source_rgba(0.12, 0.04, 0.35, 0.25); ctx.fill()
    # Écran (capot)
    rrect(ctx, 168, 452, 492, 664, 22)
    ctx.set_source(lin(0, 452, 0, 664, [(0, '#2A2933'), (1, '#17161D')])); ctx.fill()
    rrect(ctx, 168, 452, 492, 664, 22)
    ctx.set_source_rgba(*hexc('#C9CCD6')); ctx.set_line_width(5); ctx.stroke()
    sx0, sy0, sx1, sy1 = 182, 466, 478, 652
    ctx.save(); rrect(ctx, sx0, sy0, sx1, sy1, 12); ctx.clip()
    wallpaper(ctx, sx0, sy0, sx1, sy1)
    window(ctx, 208, 494, 400, 616, 9)
    ctx.restore()
    # Encoche de la caméra
    rrect(ctx, 306, 462, 354, 476, 7); ctx.set_source_rgba(*hexc('#17161D')); ctx.fill()
    # Base (repose-poignets vu de face) avec l'encoche d'ouverture
    rrect(ctx, 126, 656, 534, 692, 14)
    ctx.set_source(lin(0, 656, 0, 692, [(0, '#FBFCFE'), (0.55, '#E7E9EF'), (1, '#C3C7D2')])); ctx.fill()
    rrect(ctx, 290, 656, 370, 668, 6); ctx.set_source_rgba(*hexc('#B3B7C4')); ctx.fill()

OFFSET = (14, 46)        # décalage de l'ensemble
LAPTOP = (34, 92, 0.88)  # décalage x, y et échelle du portable (dessiné dans le repère d'origine)

def draw(size, path):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, size, size)
    ctx = cairo.Context(surf)
    ctx.scale(size / 1024, size / 1024)
    for i in range(18):
        squircle(ctx, 100, 108 + i * 0.6, 824, 824)
        ctx.set_source_rgba(0.12, 0.05, 0.35, 0.012); ctx.fill()
    pattern = background_pattern()
    squircle(ctx, 100, 100, 824, 824)
    ctx.set_source(pattern); ctx.fill_preserve()
    ctx.set_source_rgba(1, 1, 1, 0.22); ctx.set_line_width(3); ctx.stroke()
    ctx.save()
    squircle(ctx, 100, 100, 824, 824); ctx.clip()
    ctx.translate(*OFFSET)
    imac(ctx)
    lx, ly, ls = LAPTOP
    ctx.translate(lx, ly); ctx.scale(ls, ls)
    # Le motif du fond doit suivre le même repère que le portable pour que la découpe soit invisible.
    m = cairo.Matrix(); m.translate(OFFSET[0] + lx, OFFSET[1] + ly); m.scale(ls, ls); pattern.set_matrix(m)
    laptop(ctx, pattern)
    ctx.restore()
    surf.write_to_png(path)

if __name__ == '__main__':
    draw(1024, sys.argv[1] if len(sys.argv) > 1 else 'AppIcon-1024.png')
