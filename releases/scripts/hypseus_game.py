"""Prepare a Hypseus Singe game (Karis's framework: Brain Dead 13, the Badlands / Esh / Road Blaster / Hayate
remakes, ...) for the LaserdiscGames core. Used by laserdisc_setup.py; standard library only.

A Hypseus package is a folder with <game>.txt (framefile), the .m2v and .ogg, and <game>.zip with
singe/<game>/... and, for the newer games, singe/FrameworkKimmy/... The core's engine wants one flat folder and
a 360x240 overlay, so flatten() writes:
  - every script and settings file, by its base name,
  - the pictures, scaled from the overlay size they were drawn for,
  - _shim_entry.singe: the Hypseus calls the engine does not have, and the frame numbers of a 24 fps game
    converted to those of its 29.97 fps video.
"""
import os
import re
import struct
import zipfile
import zlib

import singe_pure

OVL_W, OVL_H = 360, 240
FONT_SIZES = (6, 8, 10, 12, 14, 16, 18, 20, 24, 28)

SHIM = r'''-- MiSTer Hypseus Singe compatibility shim
local _SHIM_GAME_FPS = @GAME_FPS@
local _SHIM_DISC_FPS = @DISC_FPS@
local _SHIM_LFS_FILES = {@LFS@}
local _SHIM_FONTS = {
@FONTS@
}
local _SHIM_DEFAULT_FONT = "@DEFAULT_FONT@"
local _SHIM_MIN_FONT = @MIN_FONT@
local _SHIM_REMAP_BTN = @REMAP@

function singeVersion() return 2.12 end
function setOverlaySize(m) end
function scoreBezelEnable(b) end
function scoreBezelClear() end
function scoreBezelScore(p, s) end
function scoreBezelLives(p, l) end
function scoreBezelCredits(c) end
function scoreBezelGetState() return false end
function scoreBezelTwinScoreOn(b) end
function bezelEnable(b) end
function setOverlayResolution(w, h) end
function overlaySetResolution(w, h) end
function musicLoad(p) return -1 end
function musicPlay(h, l) return -1 end
function musicStop() end
function musicPause() end
function musicResume() end
function musicVolume(v) end
function musicIsPlaying() return false end
function videoGetVolume() return 64 end
function videoSetVolume(v) end
function soundGetVolume() return 64 end
function soundSetVolume(v) end
function musicGetVolume() return 64 end
function musicSetVolume(v) end
function overlayBox(x1, y1, x2, y2) end
function overlayLine(x1, y1, x2, y2) end
function overlayEllipse(x, y, rx, ry) end
function overlayOffset(x, y) return 0, 0 end
function singeQuit() end
function singeSetGameName(n) end
function singeGetScriptPath() return "" end
function singeGetPauseFlag() return false end
function singeWantsCrosshairs() return true end
function keyboardCatchQuit(b) end
function discAudioSuffix(s) end
function vldpFlash() end
function vldpGetScale() return 1 end
function vldpGetWidth()  return (dip_Res == 1) and 720 or 360 end
function vldpGetHeight() return (dip_Res == 1) and 480 or 240 end

-- Controller / multi-mouse stubs (MiSTer HAL provides 1P lightgun/mouse + gamepad)
function controllerHowMany() return 0 end
function controllerGetPadding() return 0 end
function controllerSetPadding(p) end
function controllerPad(i) return 0 end
function controllerTriggers(i) return 0, 0 end
function mouseHowManyReal() return 1 end
function mouseIndexSelect(i) end

-- Sound & sprite extra APIs
function soundStop(h) end
function soundFullStop() end
function soundPause(h) end
function soundResume(h) end
function spriteUnload(s) end
function spriteResetColorKey(s) end
function spriteRotate(s, a) return s end

-- Spritesheet support: Hypseus spriteLoadFrames(numFrames, path) OR (path, cols, rows)
local _orig_spriteLoad = spriteLoad
local _orig_spriteDraw = spriteDraw
local _orig_spriteGetWidth = spriteGetWidth
local _orig_spriteGetHeight = spriteGetHeight
function spriteGetWidth(s)  if s == nil then return 0 end return _orig_spriteGetWidth(s) or 0 end
function spriteGetHeight(s) if s == nil then return 0 end return _orig_spriteGetHeight(s) or 0 end
function spriteLoadFrames(a, b, c)
    local path = (type(a) == "string") and a or b
    if type(path) ~= "string" then return 0 end
    return _orig_spriteLoad(path)
end
function spriteDrawFrame(x, y, spr, frame)
    if spr ~= nil then _orig_spriteDraw(x, y, spr) end
end
function spriteFrameWidth(spr)
    if spr == nil then return 0 end
    return _orig_spriteGetWidth(spr)
end
function spriteFrameHeight(spr)
    if spr == nil then return 0 end
    return _orig_spriteGetHeight(spr)
end

function require(mod)
    if mod == "lfs" then
        return {
            dir = function(path)
                local i = 0
                return function()
                    i = i + 1
                    return _SHIM_LFS_FILES[i]
                end
            end
        }
    end
    return {}
end

-- Snap fontLoad sizes cleanly
local _orig_fontLoad = fontLoad
function fontLoad(path, size)
    local base = string.lower(string.match(path or "", "([^/\\]+)$") or "")
    local sizes = _SHIM_FONTS[base]
    if not sizes then
        base = _SHIM_DEFAULT_FONT
        sizes = _SHIM_FONTS[base]
    end
    local target = math.floor(tonumber(size) or _SHIM_MIN_FONT)
    if target < _SHIM_MIN_FONT then target = _SHIM_MIN_FONT end
    local best = sizes[1]
    local best_d = math.abs(target - best)
    for i = 2, #sizes do
        local d = math.abs(target - sizes[i])
        if d < best_d then best_d = d; best = sizes[i] end
    end
    return _orig_fontLoad(base, best)
end

-- Frame-rate scaling shim
local _SHIM_SCALE = (math.abs(_SHIM_GAME_FPS - _SHIM_DISC_FPS) > 0.05)
local _orig_discSearch = discSearch
local _orig_discSkipToFrame = discSkipToFrame
local _orig_discPlay = discPlay
local _orig_discPause = discPause
local _orig_discStop = discStop
local _orig_discGetFrame = discGetFrame
local _shim_playing = false
local _shim_cmds = 0
local _shim_cur_sf = nil
local _shim_last_sf = nil

local function _to_disc(sf)
    local d = math.floor((tonumber(sf) or 0) * _SHIM_DISC_FPS / _SHIM_GAME_FPS + 0.5)
    if d < 0 then d = 0 end
    return d
end
local function _to_script(df)
    return math.floor((tonumber(df) or 0) * _SHIM_GAME_FPS / _SHIM_DISC_FPS + 0.5)
end

if _SHIM_SCALE then
    function discSearch(f)
        _shim_cmds = _shim_cmds + 1; _shim_playing = false
        _shim_cur_sf = math.floor(tonumber(f) or 0); _shim_last_sf = _shim_cur_sf
        _orig_discSearch(_to_disc(_shim_cur_sf))
    end
    function discSkipToFrame(f)
        _shim_cmds = _shim_cmds + 1; _shim_playing = true
        _shim_cur_sf = math.floor(tonumber(f) or 0); _shim_last_sf = _shim_cur_sf
        _orig_discSkipToFrame(_to_disc(_shim_cur_sf))
    end
    function discPlay()
        _shim_cmds = _shim_cmds + 1; _shim_playing = true; _shim_cur_sf = nil; _orig_discPlay()
    end
    function discPause() _shim_playing = false; _orig_discPause() end
    function discStop() _shim_cmds = _shim_cmds + 1; _shim_playing = false; _orig_discStop() end
    function discGetFrame()
        if _shim_cur_sf ~= nil then return _shim_cur_sf end
        return _to_script(_orig_discGetFrame())
    end
    function discSkipForward(n) discSkipToFrame(discGetFrame() + (tonumber(n) or 0)) end
    function discSkipBackward(n) discSkipToFrame(discGetFrame() - (tonumber(n) or 0)) end
    function discStepForward() discSearch(discGetFrame() + 1) end
    function discStepBackward() discSearch(discGetFrame() - 1) end
end

dofile("@ENTRY@")

if _SHIM_SCALE and onOverlayUpdate ~= nil then
    local _orig_onOverlayUpdate = onOverlayUpdate
    function onOverlayUpdate()
        if _shim_playing then
            local target_sf = _to_script(_orig_discGetFrame())
            if _shim_last_sf ~= nil and target_sf > _shim_last_sf + 1 and (target_sf - _shim_last_sf) <= 6 then
                for sf = _shim_last_sf + 1, target_sf - 1 do
                    local c0 = _shim_cmds; _shim_cur_sf = sf
                    _orig_onOverlayUpdate()
                    if _shim_cmds ~= c0 then _shim_cur_sf = nil; return 1 end
                end
            end
            _shim_cur_sf = target_sf
            local c0 = _shim_cmds
            local ret = _orig_onOverlayUpdate()
            if _shim_cmds == c0 then _shim_last_sf = target_sf end
            _shim_cur_sf = nil
            return ret
        else
            return _orig_onOverlayUpdate()
        end
    end
end

-- Older games test for the last picture of a clip in two states in a row, or for the only picture of a still
-- right after the jump to it. That needs several updates per picture; the core gives one, so update again
-- until the state stays the same.
if not _SHIM_REMAP_BTN and onOverlayUpdate ~= nil then
    local _upd = onOverlayUpdate
    function onOverlayUpdate()
        local ret
        for i = 1, 5 do
            local state, level = lvlState, currentLevel
            ret = _upd()
            if lvlState == state and currentLevel == level then break end
        end
        return ret
    end
end

if _SHIM_REMAP_BTN then
    local function _map_sw(sw)
        if sw == 8 then return 6 elseif sw == 6 then return 7 elseif sw == 7 then return 8 end
        return sw
    end
    if onInputPressed ~= nil then
        local _op = onInputPressed
        function onInputPressed(sw) return _op(_map_sw(sw)) end
    end
    if onInputReleased ~= nil then
        local _or = onInputReleased
        function onInputReleased(sw) return _or(_map_sw(sw)) end
    end
end
'''


def scripts_zip(idx):
    """The package's script zip among a folder's files (lower-case name -> path), or None."""
    for low, path in sorted(idx.items()):
        if low.endswith(".zip") and zip_has_scripts(path):
            return path
    return None


def zip_has_scripts(f):
    try:
        with zipfile.ZipFile(f) as z:
            return any(n.lower().endswith(".singe") for n in z.namelist())
    except (OSError, zipfile.BadZipFile):
        return False


def is_hypseus(idx):
    """True for an unpacked package: the framework scripts lie in folders of their own."""
    return "globals.singe" in idx and "toolbox.singe" in idx and "framework.singe" in idx


def _collect(src):
    """-> [(path inside the package, bytes)] from a zip file or a folder."""
    out = []
    if os.path.isdir(src):
        for root, dirs, files in os.walk(src):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for f in sorted(files):
                if f.lower().endswith((".singe", ".cfg", ".png", ".ttf", ".wav")) and not f.startswith("._"):
                    p = os.path.join(root, f)
                    with open(p, "rb") as fh:
                        out.append((os.path.relpath(p, src).replace(os.sep, "/"), fh.read()))
    else:
        with zipfile.ZipFile(src) as z:
            for i in z.infolist():
                if not i.is_dir() and i.filename.lower().endswith((".singe", ".cfg", ".png", ".ttf", ".wav")) \
                        and "__MACOSX" not in i.filename:
                    out.append((i.filename.replace("\\", "/"), z.read(i)))
    return out


def scale_png(data, bw, bh):
    """A PNG drawn for a bw x bh overlay -> PNG bytes for 360x240 (area average, alpha weighted)."""
    w, h, px = singe_pure.read_png_bytes(data)
    nw, nh = max(1, round(w * OVL_W / bw)), max(1, round(h * OVL_H / bh))
    rows = []
    def spans(n, m):
        out = []
        for i in range(m):
            a, b = i * n / m, (i + 1) * n / m
            j, s = int(a), []
            while j < b and j < n:
                s.append((j, min(b, j + 1) - max(a, j)))
                j += 1
            out.append([(j, c) for j, c in s if c > 1e-9])
        return out
    xs, ys = spans(w, nw), spans(h, nh)
    for sy in ys:
        row = bytearray(b"\0")
        for sx in xs:
            r = g = b = al = tot = 0.0
            for y, cy in sy:
                o = y * w
                for x, cx in sx:
                    k, c = (o + x) * 4, cx * cy
                    a = px[k + 3] * c
                    r += px[k] * a; g += px[k + 1] * a; b += px[k + 2] * a
                    al += a; tot += c
            if al:
                row += bytes((int(r / al + .5), int(g / al + .5), int(b / al + .5), int(al / tot + .5)))
            else:
                row += b"\0\0\0\0"
        rows.append(bytes(row))
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", nw, nh, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))


def flatten(src, dest, game, video, game_fps, disc_fps, remap=True):
    """src: the script zip or an unpacked package. game: main script's name without .singe (or None).
    video: (w, h) of the original video. remap: swap the buttons as Karis's framework expects.
    Returns the entry script's name. Raises ValueError."""
    files = _collect(src)
    os.makedirs(dest, exist_ok=True)
    scripts = [p for p, _ in files if p.lower().endswith(".singe")]
    mains = [p for p, d in files if p.lower().endswith(".singe") and b"globals.singe" in d
             and p.rsplit("/", 1)[-1].lower() != "globals.singe"]
    want = [p for p in mains if game and p.rsplit("/", 1)[-1].lower() == game.lower() + ".singe"]
    if not (want or mains):
        raise ValueError("no main .singe script in the game's script zip (%d scripts)" % len(scripts))
    main = (want or mains)[0]
    fw = lambda p: "/framework" in ("/" + p.lower().rsplit("/", 1)[0])
    best = {}
    for p, d in files:
        base = p.rsplit("/", 1)[-1]
        low, inlow = base.lower(), "/" + p.lower()
        if low.endswith(".cfg"):
            rank = 1 if fw(p) else 0                       # default.cfg is read from the framework's folder
        else:
            rank = 0 if fw(p) else 2                       # everything else: the game's own file wins
            if low.endswith(".png") and "/lores/" in inlow:
                rank += 1                                  # drawn for 720x540: closest to the core's overlay
            elif low.endswith(".png") and ("/ultralo/" in inlow or "/minimal/" in inlow):
                rank -= 3                                  # too coarse, last choice
        if low not in best or rank > best[low][0]:
            best[low] = (rank, base, p, d)
    pngs, fonts = [], []
    for low, (_, base, p, d) in sorted(best.items()):
        if low.endswith(".png"):
            if "marquee" in low and not any(low.encode() in d2.lower() for p2, d2 in files if p2.lower().endswith(".singe")):
                continue                                   # front-end artwork, never shown by the game
            try:
                d = scale_png(d, *((720, 540) if "/lores/" in "/" + p.lower() else video))
            except (ValueError, KeyError, IndexError, struct.error, zlib.error):
                continue                                   # not a PNG the engine could show
            pngs.append(base)
        elif low.endswith(".ttf"):
            fonts.append(base)
        elif low == "game.cfg":
            # "Show Moves" off hides the direction arrows; the framework's own default is on
            d = re.sub(rb"(?m)^(dip_ShowAction\s*=\s*)0", rb"\g<1>4", d)
        elif low == "main.singe":
            # the controls page shows an Xbox pad: go on to the next page (older frameworks)
            m = re.search(rb"discSkipToFrame\(frameControls\)(?P<a>.{0,400}?if frameSpecial ~= frameControls then\s*"
                          rb"lvlState = )branch02", d, re.S)
            if m and not fw(p):
                d = d[:m.start()] + b"discSkipToFrame(frameSpecial )" + m.group("a") + b"branch03" + d[m.end():]
        with open(os.path.join(dest, base), "wb") as fh:
            fh.write(d)
    if not fonts:
        raise ValueError("no .ttf font in the game's script zip")
    default = next((f for f in fonts if f.lower() == "font.ttf"), fonts[0])
    sizes = ", ".join(str(s) for s in FONT_SIZES)
    entry = main.rsplit("/", 1)[-1]
    shim = (SHIM.replace("@GAME_FPS@", "%.6f" % game_fps).replace("@DISC_FPS@", "%.6f" % disc_fps)
            .replace("@LFS@", ", ".join('"%s"' % n for n in sorted(pngs)))
            .replace("@FONTS@", ",\n".join('  ["%s"] = {%s}' % (f.lower(), sizes) for f in sorted(fonts)))
            .replace("@DEFAULT_FONT@", default.lower()).replace("@MIN_FONT@", str(FONT_SIZES[0]))
            .replace("@ENTRY@", entry).replace("@REMAP@", "true" if remap else "false"))
    # convert_singe.py renders the font sizes it finds in fontLoad calls
    shim += "\n" + "".join('-- fontLoad("%s", %d)\n' % (f, s) for f in sorted(fonts) for s in FONT_SIZES)
    with open(os.path.join(dest, "_shim_entry.singe"), "w", encoding="latin-1", newline="\n") as fh:
        fh.write(shim)
    return "_shim_entry.singe"
