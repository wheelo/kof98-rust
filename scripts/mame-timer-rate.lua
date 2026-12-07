-- Game-time check: log the round timer (`$10A83A`) whenever it changes, so this crate and MAME can
-- be compared on "how many frames per timer unit" rather than on a frame number.
--
-- Frame N is not the same moment in the two emulators (ours reaches the match ~60 frames earlier), so
-- what matters is the *rate*. KOF '98's round timer decrements once per unit; if our rate differs the
-- game is running at the wrong speed even though the picture is right.
--
-- Run (from a checkout that has games/mame/mame and games/romsets):
--
--   ./games/mame/mame kof98 -rompath games/romsets -video none -sound none -nothrottle \
--       -skip_gameinfo -autoboot_script portable-kof98/scripts/mame-timer-rate.lua
--   # -> /tmp/mame-timer.txt, one "frame value" line per change
--
-- The equivalent on our side (`KOF98_STATE_EVERY=1` prints the same byte as `timer(283a)`):
--
--   KOF98_STATE_EVERY=1 portable-kof98 audio .roms-local --bios .roms-local/bios --frames 2400 \
--       --input /tmp/kof_curve.txt | grep -oE 'f[0-9]+:.*timer\(283a\)=[0-9a-f]+'

local LIMIT = 3200
local TIMER = 0x10A83A

local machine = manager.machine
local space = machine.devices[":maincpu"].spaces["program"]
local fA = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 A"]
local fRight = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 Right"]
-- START is its own port; looking it up in JOY1 yields nil and a silent no-op (that bug once made a
-- whole comparison run without ever pressing start).
local fStart = machine.ioport.ports[":edge:joy:START"].fields["1 Player Start"]
local fCoin = machine.ioport.ports[":AUDIO_COIN"].fields["Coin 1"]
assert(fStart, "START field not found")
assert(fCoin, "COIN field not found")
assert(fA, "A field not found")

local sched = {}
local function ev(f, fld)
    sched[f] = sched[f] or {}
    table.insert(sched[f], fld)
end
ev(1150, fCoin)
ev(1200, fStart)
for f = 1300, LIMIT, 30 do ev(f, fA) end
for f = 1420, LIMIT, 180 do ev(f, fRight) end

local held = {}
local frame = 0
local prev = -1
local out = io.open("/tmp/mame-timer.txt", "w")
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
    local t = space:read_u8(TIMER)
    if t ~= prev then
        out:write(string.format("%d %02x\n", frame, t))
        prev = t
    end
    if frame >= LIMIT then
        out:close()
        machine:exit()
    end
end)
