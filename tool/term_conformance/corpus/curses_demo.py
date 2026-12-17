# A small curses program for the census: colors, every attribute, a box, a
# scrolling region, line insertion and deletion, the mouse and the keypad,
# then waits for q. Written for twk_term's tests; no input of anyone's.
import curses


def main(scr):
    curses.start_color()
    curses.use_default_colors()
    for i in range(1, 8):
        curses.init_pair(i, i, -1)
    curses.curs_set(0)
    scr.keypad(True)
    curses.mousemask(curses.ALL_MOUSE_EVENTS | curses.REPORT_MOUSE_POSITION)
    scr.box()
    attrs = [
        ("bold", curses.A_BOLD),
        ("dim", curses.A_DIM),
        ("underline", curses.A_UNDERLINE),
        ("reverse", curses.A_REVERSE),
        ("standout", curses.A_STANDOUT),
        ("blink", curses.A_BLINK),
        ("italic", getattr(curses, "A_ITALIC", 0)),
    ]
    for row, (name, a) in enumerate(attrs, start=1):
        scr.addstr(row, 2, name, a)
    for c in range(1, 8):
        scr.addstr(9, 2 + c * 4, "c%d" % c, curses.color_pair(c))
    win = curses.newwin(6, 40, 11, 2)
    win.scrollok(True)
    win.idlok(True)
    for n in range(12):
        win.addstr("scroll line %d\n" % n)
    win.move(2, 0)
    win.insertln()
    win.deleteln()
    win.refresh()
    scr.addstr(18, 2, "READY: press q")
    scr.refresh()
    while True:
        ch = scr.getch()
        if ch == ord("q"):
            break


curses.wrapper(main)
