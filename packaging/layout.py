"""Lays out the disk image's window: where the icons sit and the picture behind them.

Finder keeps this in a file called .DS_Store. Asking Finder to write it needs its window on
screen and permission to control it, so the file is written here instead.
Usage: layout.py /Volumes/Wavesnap
"""
import ctypes
import plistlib
import struct
import sys

volume = sys.argv[1]
background = f"{volume}/.background/background.tiff"
ICONS = {"Wavesnap.app": (170, 138), "Applications": (470, 138)}
WIDTH, HEIGHT = 640, 498


def alias(path):
    """The old-style pointer to a file that Finder wants for a background picture."""
    carbon = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")
    carbon.GetHandleSize.restype = ctypes.c_long
    carbon.GetHandleSize.argtypes = [ctypes.c_void_p]
    ref, folder, handle = ctypes.create_string_buffer(80), ctypes.c_ubyte(), ctypes.c_void_p()
    if carbon.FSPathMakeRef(path.encode(), ref, ctypes.byref(folder)):
        sys.exit(f"can't find {path}")
    if carbon.FSNewAlias(None, ref, ctypes.byref(handle)):
        sys.exit(f"can't point to {path}")
    start = ctypes.cast(handle, ctypes.POINTER(ctypes.c_void_p))[0]
    return ctypes.string_at(start, carbon.GetHandleSize(handle))


def record(name, code, kind, data):
    return (name.lower(), code), (struct.pack(">I", len(name)) + name.encode("utf-16-be")
                                  + code.encode() + kind.encode() + data)


def blob(data):
    return struct.pack(">I", len(data)) + data


def settings(values):
    return blob(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))


records = [
    record(".", "bwsp", "blob", settings({
        # The title bar takes 28 points of the height.
        "WindowBounds": "{{200, 200}, {%d, %d}}" % (WIDTH, HEIGHT + 28),
        "ShowSidebar": False, "ShowToolbar": False, "ShowStatusBar": False, "ShowPathbar": False,
        "ShowTabView": False, "ContainerShowSidebar": False, "PreviewPaneVisibility": False, "SidebarWidth": 0,
    })),
    record(".", "icvl", "type", b"icnv"),
    record(".", "icvp", "blob", settings({
        "viewOptionsVersion": 1, "backgroundType": 2, "backgroundImageAlias": alias(background),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "iconSize": 112.0, "textSize": 13.0, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "arrangeBy": "none", "labelOnBottom": True, "showIconPreview": True, "showItemInfo": False,
    })),
    record(".", "vSrn", "long", struct.pack(">I", 1)),
]
records += [record(name, "Iloc", "blob", blob(struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000)))
            for name, (x, y) in ICONS.items()]
records.sort(key=lambda entry: entry[0])

# One leaf holds everything. The file is a set of blocks, each a power of two long.
leaf = struct.pack(">II", 0, len(records)) + b"".join(data for _, data in records)
if len(leaf) > 4096:
    sys.exit("the layout no longer fits in one block")
BLOCKS = [(0x800, 11), (0x20, 5), (0x1000, 12)]     # where each starts and its size: index, tree, leaf
index = struct.pack(">II", len(BLOCKS), 0)
index += b"".join(struct.pack(">I", start | power) for start, power in BLOCKS).ljust(1024, b"\0")
index += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
free = {power: [] for power in range(32)}
for power in range(6, 11):
    free[power] = [1 << power]                      # 0x40, 0x80 … 0x400 lie between the first blocks
for power in range(13, 31):
    free[power] = [1 << power]
for power in range(32):
    index += struct.pack(">I", len(free[power])) + b"".join(struct.pack(">I", start) for start in free[power])

data = bytearray(0x2000)
data[0:0x20] = b"Bud1" + struct.pack(">III", 0x800, 0x800, 0x800) + b"\0" * 16
data[0x20:0x34] = struct.pack(">IIIII", 2, 0, len(records), 1, 0x1000)
data[0x800:0x800 + len(index)] = index
data[0x1000:0x1000 + len(leaf)] = leaf
with open(f"{volume}/.DS_Store", "wb") as file:
    file.write(b"\0\0\0\x01" + bytes(data))
