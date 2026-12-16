import cairocffi as cairo, math, sys
def rrect(ctx, x0, y0, x1, y1, r):
    ctx.new_sub_path()
    ctx.arc(x1 - r, y0 + r, r, -math.pi/2, 0); ctx.arc(x1 - r, y1 - r, r, 0, math.pi/2)
    ctx.arc(x0 + r, y1 - r, r, math.pi/2, math.pi); ctx.arc(x0 + r, y0 + r, r, math.pi, 3*math.pi/2)
    ctx.close_path()
def draw(px, path):
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, px, px)
    c = cairo.Context(s); c.scale(px / 36.0, px / 36.0)
    c.set_source_rgba(0, 0, 0, 1)
    # iMac : contour de l'écran + menton plein
    c.set_line_width(2.6)
    rrect(c, 10.3, 5.3, 33.7, 23.7, 2.6); c.stroke()
    c.rectangle(10.3, 20.0, 23.4, 3.7); c.fill()
    # pied droit (col) puis pied coudé, comme l'iMac 2015
    c.rectangle(18.6, 23.5, 6.8, 4.6); c.fill()
    rrect(c, 17.8, 28.0, 26.2, 30.4, 1.0); c.fill()
    # découpe autour du portable
    c.set_operator(cairo.OPERATOR_CLEAR)
    rrect(c, 0.6, 14.4, 19.4, 31.6, 3.2); c.fill()
    c.set_operator(cairo.OPERATOR_OVER)
    # portable
    c.set_line_width(2.4)
    rrect(c, 4.2, 17.2, 16.0, 26.6, 1.8); c.stroke()
    rrect(c, 1.8, 27.0, 18.4, 29.8, 1.4); c.fill()
    s.write_to_png(path)
draw(18, sys.argv[1]); draw(36, sys.argv[2]); draw(144, sys.argv[3])
