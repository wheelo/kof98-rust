-- Dump the Z80 sound RAM of a running MAME session at a *game-state* marker, so it can be compared
-- with this crate's `KOF98_SND_SNAP_AT` dump of the same address range.
--
-- Framing: frame numbers are not comparable between the two emulators, but `$10A786` becoming `$18`
-- (a match starting) is. Both sides are dumped N frames after that, so "the driver state N frames
-- into a match" is compared rather than "the driver state at frame 2000".
--
--   ./games/mame/mame kof98 -rompath games/romsets -video none -sound none -nothrottle \
--       -skip_gameinfo -autoboot_script portable-kof98/scripts/mame-sndram-dump.lua
--   # -> /tmp/mame_sndram.bin (0x800 bytes, $F800-$FFFF)
--
-- On our side the same curve and marker give the same frame (2012 at the time of writing), so:
--   KOF98_SND_SNAP_AT=2112 KOF98_SND_SNAP_PATH=/tmp/our_sndram.bin \
--       portable-kof98 audio <roms> --bios <bios> --frames 2113 --input <curve>
--
-- Then `scripts/sndram-compare.py /tmp/mame_sndram.bin /tmp/our_sndram.bin`.

local MARKER = 0x10A786
local AFTER = 100 -- frames after the marker to dump
local LIMIT = 4000

local machine = manager.machine
local main = machine.devices[":maincpu"].spaces["program"]
local snd = machine.devices[":audiocpu"].spaces["program"]
local fA = machine.ioport.ports[":edge:joy:JOY1"].fields["P1 A"]
local fStart = machine.ioport.ports[":edge:joy:START"].fields["1 Player Start"]
local fCoin = machine.ioport.ports[":AUDIO_COIN"].fields["Coin 1"]
assert(fStart, "START field not found")
assert(fCoin, "COIN field not found")

-- The same curve as the audio/picture comparisons, minus the `right` presses (both sides then reach
-- the match marker on the *same* frame, which is what makes the dump comparable at all).
local sched = {}
local function ev(f, fld)
    sched[f] = sched[f] or {}
    table.insert(sched[f], fld)
end
ev(1150, fCoin)
ev(1200, fStart)
for f = 1300, LIMIT, 30 do ev(f, fA) end

local held = {}
local frame = 0
local mark = nil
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
    if mark == nil and main:read_u8(MARKER) == 0x18 then
        mark = frame
        print(string.format("in-match marker at frame %d", frame))
    end
    if mark and frame == mark + AFTER then
        local f = io.open("/tmp/mame_sndram.bin", "wb")
        for a = 0xF800, 0xFFFF do
            f:write(string.char(snd:read_u8(a)))
        end
        f:close()
        print(string.format("dumped sound RAM at frame %d", frame))
        machine:exit()
    end
    if frame > LIMIT then
        machine:exit()
    end
end)
