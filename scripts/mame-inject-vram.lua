-- Inject this crate's renderer inputs into MAME, then screenshot what MAME draws from them.
--
-- Why: two emulators' *screens* at "the same frame" can never be compared exactly, because their
-- CPUs diverge. Their *renderers* can: give both the same VRAM and palette and the pictures must
-- match. This script takes a dump written by `KOF98_DUMP_VRAM=<path>` (65536 VRAM words followed by
-- 4096 visible palette words, both u16 little-endian) and writes it into MAME through the same ports
-- the game uses.
--
--   KOF98_DUMP_VRAM=/tmp/vram.bin portable-kof98 audio <roms> --bios <bios> --frames N \
--       --input <curve>          # dump at frame N (the last one rendered)
--   ./games/mame/mame kof98 -rompath games/romsets -video none -sound none -nothrottle \
--       -skip_gameinfo -autoboot_script portable-kof98/scripts/mame-inject-vram.lua
--   # -> /tmp/mame_injected.png, rendered from *our* VRAM/palette
--
-- The palette is written into both banks so that whichever one MAME happens to have selected ends up
-- holding our colours (§system latch: palette bank is address-decoded at $3A000E / $3A001E).

local INPUT = "/tmp/vram.bin"
local OUT = "/tmp/mame_injected.png"
local AT_FRAME = 3000 -- after the game has drawn something
local VRAM_WORDS = 65536
local PAL_WORDS = 4096

local machine = manager.machine
local main = machine.devices[":maincpu"].spaces["program"]
local screen = machine.screens[":screen"]

local function read_dump()
    local f = io.open(INPUT, "rb")
    if not f then
        error("cannot open " .. INPUT .. " (write it with KOF98_DUMP_VRAM=<path>)")
    end
    local bytes = f:read("a")
    f:close()
    local words = {}
    for i = 1, #bytes, 2 do
        local lo = string.byte(bytes, i)
        local hi = string.byte(bytes, i + 1) or 0
        words[#words + 1] = lo + hi * 256
    end
    return words
end

local words = read_dump()
assert(#words >= VRAM_WORDS + PAL_WORDS, "dump is too short: " .. #words .. " words")

local frame = 0
local injected = false
emu.register_frame_done(function()
    frame = frame + 1
    -- Inject at the end of AT_FRAME; the *next* frame is rendered from the injected VRAM and
    -- snapshotted at the end of AT_FRAME + 1. (MAME renders during the frame, so a snapshot taken in
    -- the same callback would still show the pre-injection picture.)
    if not injected and frame == AT_FRAME then
        injected = true
    else
        if not injected then
            if frame > AT_FRAME then machine:exit() end
            return
        end
        if frame == AT_FRAME + 1 then
            print(string.format("snapshot after injection (frame %d)", frame))
            screen:snapshot(OUT)
            machine:exit()
        end
        return
    end

    -- VRAM: address port $3C0000, data port $3C0002, increment $3C0004.
    local saved_addr = main:read_u16(0x3C0000)
    local saved_mod = main:read_u16(0x3C0004)
    main:write_u16(0x3C0004, 1)
    for i = 0, VRAM_WORDS - 1 do
        main:write_u16(0x3C0000, i)
        main:write_u16(0x3C0002, words[i + 1])
    end
    -- Put the pointers back: the game keeps writing VRAM during the frame that is rendered, so
    -- leaving `$3C0000`/`$3C0004` clobbered makes it scribble over the injected picture.
    main:write_u16(0x3C0004, saved_mod)
    main:write_u16(0x3C0000, saved_addr)
    print(string.format("restored vram addr=%04x mod=%04x", saved_addr, saved_mod))

    -- Palette: select bank 0, write our 4096 visible words there, and LEAVE the latch on bank 0.
    -- Toggling banks and leaving the latch on 1 makes the game's own palette writes land in the wrong
    -- bank afterwards, which showed up as a blank-white frame.
    if os.getenv("INJECT_PAL") ~= "0" then
        main:write_u16(0x3A000E, 0)
        for i = 0, PAL_WORDS - 1 do
            main:write_u16(0x400000 + 2 * i, words[VRAM_WORDS + i + 1])
        end
    end

    print(string.format("injected at frame %d (%d VRAM + %d palette words)", frame, VRAM_WORDS, PAL_WORDS))
end)
