# Layout of the disk image window, read by dmgbuild (see tools/make_dmg.sh).
# Positions are icon centers, in points from the top left of the window's content.

files = [
    "build/iMacLink Host.app",
    "build/iMacLink Viewer.app",
    "build/dmg/Read Me.txt",
    "build/dmg/GitHub.webloc",
]
symlinks = {"Applications": "/Applications"}
hide_extensions = ["Read Me.txt", "GitHub.webloc"]

background = "docs/dmg/background.png"      # background@2x.png is added for Retina displays
icon = "Resources/AppIcon.icns"             # icon of the mounted disk

format = "UDZO"
filesystem = "HFS+"
window_rect = ((200, 120), (660, 540))
icon_size = 120
text_size = 13
icon_locations = {
    "iMacLink Host.app": (105, 200),
    "iMacLink Viewer.app": (250, 200),
    "Applications": (555, 200),
    "Read Me.txt": (260, 407),
    "GitHub.webloc": (400, 407),
}
