# Run dmgbuild -s Packaging/dmg.py -Dapp=/path/to/Bezelane.app Bezelane Bezelane.dmg
from pathlib import Path

assets = Path("Packaging").resolve()
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
background = str(assets / "Background.png")
icon = str(assets / "Bezelane.icns")
window_rect = ((180, 160), (660, 420))
icon_locations = {"Bezelane.app": (178, 208), "Applications": (482, 208)}
icon_size = 104
text_size = 13
format = "UDZO"
