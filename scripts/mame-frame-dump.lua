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
local FRAMES = { 300, 600, 1200, 1600, 2000, 2100, 2200, 2400, 3000 }
local LIMIT = 3000

local machine = manager.machine
local screen = machine.screens[":screen"]
local fA = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 A"]
local fRight = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 Right"]
local fStart = machine.ioport.ports[":edge:joy:JOY1"].fields["1 Player Start"]
local fCoin = machine.ioport.ports[":AUDIO_COIN"].fields["Coin 1"]

local sched = {}
local function ev(f, fld)
    sched[f] = sched[f] or {}
    table.insert(sched[f], fld)
end
ev(1150, fCoin)
ev(1200, fStart)
for f = 1300, LIMIT, 30 do ev(f, fA) end
for f = 1420, LIMIT, 180 do ev(f, fRight) end

os.execute("mkdir -p " .. DIR)
local wanted = {}
for _, f in ipairs(FRAMES) do wanted[f] = true end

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
    end
    if frame >= LIMIT then
        machine:exit()
    end
end)
