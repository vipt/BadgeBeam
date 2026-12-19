# Layout for dmgbuild. Keep the coordinates in sync with DMGBackground.swift.
app = defines["app"]
format = "UDZO"
compression_level = 9
size = "20M"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/BadgeBeam.icns"
background = defines["background"]
window_rect = ((180, 180), (620, 354))
icon_locations = {"BadgeBeam.app": (151, 166), "Applications": (469, 166)}
icon_size = 112
text_size = 13
show_toolbar = False
show_status_bar = False
show_pathbar = False
show_sidebar = False
