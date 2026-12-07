-- MAME frame dump for the picture comparison (`docs/PICTURE-4K.md`, README "frame-by-frame").
--
-- Dumps the Neo Geo screen at chosen frames so the same frames can be rendered by this crate's
-- `LSPC` and compared pixel by pixel. Uses the same input curve as the audio comparison, so the two
-- emulators are walking the same menus.
--
-- Run (from a checkout that has games/mame/mame and games/romsets):
--
--   mkdir -p /tmp/mame_frames
--   ./games/mame/mame kof98 -rompath games/romsets -video none -sound none -nothrottle \
--       -skip_gameinfo -autoboot_script portable-kof98/scripts/mame-frame-dump.lua
--
-- Frames come from the `FRAMES` table below (add or remove as needed); each becomes
-- /tmp/mame_frames/f<frame:04>.png.
--
-- Note on alignment: frame N is "after N VBlanks since reset", the same definition as this crate's
-- `board_frame`. The two emulators do not execute identically, so a *moving* scene will differ by
-- animation phase; use frames where the picture is static (title/select screens) to judge the
-- renderer, and compare structure rather than expecting a zero pixel diff.

local DIR = "/tmp/mame_frames"
local LIMIT = 6200
-- `KOF98_NOINPUT=1` injects nothing, so both emulators play the cartridge's own attract demo: the same
-- scripted fight on both machines, with no RNG-dependent opponent/stage choice in the way. That is the
-- only way to compare *in-play* frames pixel by pixel.
local NO_INPUT = os.getenv("KOF98_NOINPUT") ~= nil
local FRAMES = {}
local explicit = os.getenv("KOF98_FRAMES")
if explicit then
    -- `KOF98_FRAMES=3536,3537,...`: exact frame list. Needed when the *animation phase* matters, e.g.
    -- the character-select portraits animate on a 3-bit counter, so only consecutive frames sweep all
    -- the phases.
    for f in explicit:gmatch("%d+") do
        FRAMES[#FRAMES + 1] = tonumber(f)
    end
else
    for f = 2900, LIMIT, 20 do
        FRAMES[#FRAMES + 1] = f
    end
end

local machine = manager.machine
local screen = machine.screens[":screen"]
local space = machine.devices[":maincpu"].spaces["program"]
-- `$10A786` is the in-match marker: it becomes `$18` once a match starts, which is how the two
-- emulators are aligned (frame N is *not* the same moment in both).
local INMATCH = 0x10A786
local fA = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 A"]
local fRight = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 Right"]
-- START lives on its own port, not on the joystick port: `:edge:joy:START` / "1 Player Start".
-- Reading it from JOY1 yields nil, and `table.insert(t, nil)` is a silent no-op — which is how an
-- earlier version of this harness ran a whole comparison without ever pressing start.
local fStart = machine.ioport.ports[":edge:joy:START"].fields["1 Player Start"]
local fCoin = machine.ioport.ports[":AUDIO_COIN"].fields["Coin 1"]
assert(fStart, "START field not found: the port tag or field name changed")
assert(fCoin, "COIN field not found")
assert(fA, "A field not found")

local sched = {}
local function ev(f, fld)
    sched[f] = sched[f] or {}
    table.insert(sched[f], fld)
end
ev(1150, fCoin)
ev(1200, fStart)
if not NO_INPUT then
    for f = 1300, LIMIT, 30 do ev(f, fA) end
    for f = 1420, LIMIT, 180 do ev(f, fRight) end
end

os.execute("mkdir -p " .. DIR)
local wanted = {}
for _, f in ipairs(FRAMES) do wanted[f] = true end
local statef = io.open("/tmp/mame-frames-state.txt", "w")
statef:write(string.format("%d %02x\n", 0, space:read_u8(INMATCH)))

local held = {}
local frame = 0
emu.register_frame_done(function()
    frame = frame + 1
    for i = #held, 1, -1 do
        if frame > held[i].until_frame then
            held[i].field:set_value(0)
            table.remove(held, i)
        end
    end
    if sched[frame] then
        for _, fld in ipairs(sched[frame]) do
            fld:set_value(1)
            table.insert(held, { field = fld, until_frame = frame + 3 })
        end
    end
    if wanted[frame] then
        screen:snapshot(string.format("%s/f%04d.png", DIR, frame))
        statef:write(string.format("%d %02x\n", frame, space:read_u8(INMATCH)))
    end
    if frame >= LIMIT then
        statef:close()
        machine:exit()
    end
end)
