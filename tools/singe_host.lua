-- Headless Singe 1 host: runs a Singe game with a stubbed API, models the disc,
-- Needs Lua 5.1. Run from the folder that holds singe/ (paths in scripts are relative to it),
-- on a copy of the game: the scripts may write their .cfg file.
-- env: OVW/OVH overlay size (Mad Dog hitboxes span 360x240), OUT report path.
-- and logs disc calls plus Lua VM instructions per overlay update.
-- usage: lua singe_host.lua <game dir> <main .singe> <script: attract seconds> [shoot seconds]

local GAMEDIR, MAIN = arg[1], arg[2]
local ATTRACT = tonumber(arg[3] or "90")
local PLAYSECS = tonumber(arg[4] or "120")
local OVW, OVH = tonumber(os.getenv("OVW") or "320"), tonumber(os.getenv("OVH") or "240")
local FPS = 29.97

local tick = 0                       -- overlay updates so far
local disc = {frame = 0, state = "stop"}
local trace = {}
local counts = {}
local assets = {png = 0, wav = 0, ttf = 0, n = 0}

os.clock = function() return tick / FPS end  -- game time, not host CPU time
local function T() return string.format("%8.2fs", tick / FPS) end
local function log(s) trace[#trace + 1] = T() .. "  f" .. disc.frame .. "  " .. s end
local function cnt(name) counts[name] = (counts[name] or 0) + 1 end

local function resolve(p)
  local base = p:match("([^/\\]+)$")
  local f = io.open(GAMEDIR .. "/" .. base, "rb")
  if f then return f, GAMEDIR .. "/" .. base end
  -- case-insensitive fallback
  for name in io.popen('ls "' .. GAMEDIR .. '"'):lines() do
    if name:lower() == base:lower() then return io.open(GAMEDIR .. "/" .. name, "rb"), GAMEDIR .. "/" .. name end
  end
  error("missing file " .. p)
end

-- disc
function discSetFPS(f) cnt("discSetFPS"); log("discSetFPS " .. f) end
function discSearch(f) cnt("discSearch"); disc.frame = f; disc.state = "pause"; log("discSearch " .. f) end
function discSkipToFrame(f) cnt("discSkipToFrame"); disc.frame = f; disc.state = "play"; log("discSkipToFrame " .. f) end
function discPlay() cnt("discPlay"); disc.state = "play"; log("discPlay") end
function discPause() cnt("discPause"); disc.state = "pause"; log("discPause") end
function discStop() cnt("discStop"); disc.state = "stop"; log("discStop") end
function discGetFrame() cnt("discGetFrame"); return disc.frame end
function discChangeSpeed(a, b) cnt("discChangeSpeed"); log("discChangeSpeed " .. a .. "," .. b) end

-- overlay / sprites / fonts
local sprites, nsprites = {}, 0
local function newsprite(w, h) nsprites = nsprites + 1; sprites[nsprites] = {w = w, h = h}; return nsprites end
function overlayClear() cnt("overlayClear") end
function overlayGetWidth() cnt("overlayGetWidth"); return OVW end
function overlayGetHeight() cnt("overlayGetHeight"); return OVH end
function colorForeground() cnt("colorForeground") end
function spriteLoad(p)
  cnt("spriteLoad")
  local f = resolve(p); local d = f:read("*a"); f:close()
  assets.png = assets.png + #d; assets.n = assets.n + 1
  local function be(i) local a, b, c, e = d:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + e end
  return newsprite(be(17), be(21))
end
function spriteDraw(x, y, s) cnt("spriteDraw"); drawn = drawn + 1; drawpx = drawpx + sprites[s].w * sprites[s].h end
function spriteGetWidth(s) cnt("spriteGetWidth"); return sprites[s].w end
function spriteGetHeight(s) cnt("spriteGetHeight"); return sprites[s].h end
local fonts, curfont = {}, 1
function fontLoad(p, size)
  cnt("fontLoad")
  local f = resolve(p); local d = f:read("*a"); f:close()
  assets.ttf = assets.ttf + #d; assets.n = assets.n + 1
  fonts[#fonts + 1] = size; return #fonts
end
function fontSelect(i) cnt("fontSelect"); curfont = i end
function fontQuality() cnt("fontQuality") end
function fontPrint(x, y, s) cnt("fontPrint"); texts = texts + 1; textchars = textchars + #tostring(s) end
function fontToSprite(s) cnt("fontToSprite"); local sz = fonts[curfont] or 12; return newsprite(math.floor(#s * sz * 0.6), sz) end
-- sound
local sounds = {}
function soundLoad(p) cnt("soundLoad"); local f = resolve(p); local d = f:read("*a"); f:close(); assets.wav = assets.wav + #d; assets.n = assets.n + 1; sounds[#sounds + 1] = p; return #sounds end
function soundPlay(i) cnt("soundPlay"); log("soundPlay " .. tostring(sounds[i])) end
-- misc
function debugPrint(s) cnt("debugPrint") end
function singeRandomize() cnt("singeRandomize"); math.randomseed(1) end
local real_dofile = dofile
function dofile(p) cnt("dofile"); local _, path = resolve(p); return real_dofile(path) end

-- instruction counting
local INSN_STEP = 100
local insns = 0
debug.sethook(function() insns = insns + INSN_STEP end, "", INSN_STEP)

local t0 = insns
dofile(GAMEDIR .. "/" .. MAIN)
local loadInsns = insns - t0
local loadMem = collectgarbage("count")

-- per-frame loop
local stats = {}
local function frame(phase)
  drawn, drawpx, texts, textchars = 0, 0, 0, 0
  local i0 = insns
  local r = onOverlayUpdate()
  local used = insns - i0
  local s = stats[phase] or {n = 0, sum = 0, max = 0, spr = 0, sprmax = 0, px = 0, pxmax = 0, txt = 0, txtmax = 0}
  s.n = s.n + 1; s.sum = s.sum + used; if used > s.max then s.max = used end
  s.spr = s.spr + drawn; if drawn > s.sprmax then s.sprmax = drawn end
  s.px = s.px + drawpx; if drawpx > s.pxmax then s.pxmax = drawpx end
  s.txt = s.txt + textchars; if textchars > s.txtmax then s.txtmax = textchars end
  stats[phase] = s
  if disc.state == "play" then disc.frame = disc.frame + 1 end
  tick = tick + 1
end

local function input(sw, ph)
  local i0 = insns
  onInputPressed(sw); frame(ph); onInputReleased(sw)
  local s = stats[ph]; s.sum = s.sum + (insns - i0)
end

for _ = 1, math.floor(ATTRACT * FPS) do frame("attract") end
log("-- coin + start")
input(SWITCH_COIN1, "play"); for _ = 1, 30 do frame("play") end
input(SWITCH_START1, "play")
math.randomseed(7)
local mx, my = OVW / 2, OVH / 2
for i = 1, math.floor(PLAYSECS * FPS) do
  mx = math.max(0, math.min(OVW - 1, mx + math.random(-12, 12)))
  my = math.max(0, math.min(OVH - 1, my + math.random(-9, 9)))
  onMouseMoved(mx, my, 0, 0)
  if i % 9 == 0 then onInputPressed(SWITCH_BUTTON1); frame("play"); onInputReleased(SWITCH_BUTTON1)
  else frame("play") end
end

-- report
local out = io.open(os.getenv("OUT") or "singe_report.txt", "w")
out:write(string.format("overlay assumed %dx%d, %d overlay updates at %.2f/s\n", OVW, OVH, tick, FPS))
out:write(string.format("script load: %d VM instructions, Lua heap after load %.0f KB, heap now %.0f KB\n", loadInsns, loadMem, collectgarbage("count")))
out:write(string.format("assets loaded: %d files, PNG %d B, WAV %d B, TTF %d B\n", assets.n, assets.png, assets.wav, assets.ttf))
for _, ph in ipairs({"attract", "play"}) do
  local s = stats[ph]
  if s then
    out:write(string.format("%-8s frames %d  VM insns/frame avg %d max %d  sprites/frame avg %.1f max %d  sprite px/frame avg %d max %d  text chars/frame avg %.1f max %d\n",
      ph, s.n, math.floor(s.sum / s.n), s.max, s.spr / s.n, s.sprmax, math.floor(s.px / s.n), s.pxmax, s.txt / s.n, s.txtmax))
  end
end
out:write("API call counts:")
local keys = {} for k in pairs(counts) do keys[#keys + 1] = k end table.sort(keys)
for _, k in ipairs(keys) do out:write(" " .. k .. "=" .. counts[k]) end
out:write("\n\ndisc/sound trace:\n")
for _, l in ipairs(trace) do out:write(l, "\n") end
out:close()
print("done")
