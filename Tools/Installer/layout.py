# dmgbuild settings. Coordinates are in Finder points and match Background.swift.
format = "UDZO"
filesystem = "HFS+"
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
background = defines["background"]

window_rect = ((180, 160), (640, 300))
default_view = "icon-view"
show_toolbar = False
show_sidebar = False
show_status_bar = False
show_pathbar = False
arrange_by = None
icon_size = 128
text_size = 13
icon_locations = {
    "Token Sidebar.app": (160, 120),
    "Applications": (480, 120),
}
