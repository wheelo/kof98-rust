// ymfm reference harness: feed it a register sequence, dump the YM2610 chip's raw output.
//
// Build (from the project root that has games/mame/3rdparty/ymfm):
//   c++ -O2 -std=c++17 -I games/mame/3rdparty/ymfm/src \
//       portable-kof98/scripts/ymfm_ref.cpp \
//       games/mame/3rdparty/ymfm/src/ymfm_opn.cpp \
//       games/mame/3rdparty/ymfm/src/ymfm_ssg.cpp \
//       games/mame/3rdparty/ymfm/src/ymfm_adpcm.cpp \
//       -o /tmp/ymfm_ref
//
// Sequence file (one opcode per line):
//   w <offset 0..3> <data 0..255>   ; write register (0=addr 1=data 2=addr_hi 3=data_hi)
//   g <n>                            ; generate n samples
//
// Output: n * 2 int32 little-endian, interleaved (data[0], data[1]) = FM left/right, raw.
// With a third argument, n int32 = the SSG slot (data[2]); ymfm keeps the SSG *out* of the FM mix.
// With a fourth argument, the file is served as the sample ROM to both ADPCM engines — without it
// the ADPCM decoders read zeros and "match" nothing.
//
// `scripts/ymfm-bit-exact.py` drives this and `examples/ym_seq.rs` over the same sequences.
#include "ymfm_opn.h"
#include <cstdio>
#include <cstdint>
#include <cstdlib>
#include <vector>
#include <string>

struct Intf : ymfm::ymfm_interface {
    const std::vector<uint8_t> *rom = nullptr;
    uint8_t ymfm_external_read(ymfm::access_class type, uint32_t address) override {
        if (rom && (type == ymfm::ACCESS_ADPCM_A || type == ymfm::ACCESS_ADPCM_B))
            return (address < rom->size()) ? (*rom)[address] : 0;
        return 0;
    }
};

int main(int argc, char **argv) {
    if (argc < 3) {
        std::fprintf(stderr, "usage: %s <sequence.txt> <out.raw> [ssg.raw] [adpcm-rom]\n", argv[0]);
        return 2;
    }
    FILE *seq = std::fopen(argv[1], "r");
    if (!seq) { std::perror("sequence"); return 1; }
    FILE *out = std::fopen(argv[2], "wb");
    if (!out) { std::perror("out"); return 1; }
    FILE *out2 = nullptr;
    if (argc >= 4) {
        out2 = std::fopen(argv[3], "wb"); // SSG only (data[2]) as i32 per sample
        if (!out2) { std::perror("out2"); return 1; }
    }

    Intf intf;
    std::vector<uint8_t> rom;
    if (argc >= 5) {
        FILE *rf = std::fopen(argv[4], "rb"); // optional sample ROM served to both ADPCM engines
        if (rf) {
            std::fseek(rf, 0, SEEK_END); long sz = std::ftell(rf); std::fseek(rf, 0, SEEK_SET);
            rom.resize(sz); if (std::fread(rom.data(), 1, sz, rf) != (size_t)sz) rom.clear();
            std::fclose(rf);
            intf.rom = &rom;
        }
    }
    ymfm::ym2610 chip(intf, 0x3f); // all six FM channels (default 0x36 masks ch0/ch3)
    chip.set_fidelity(ymfm::OPN_FIDELITY_MED); // clock/144 == our FM_RATE (55,555 Hz)
    std::fprintf(stderr, "[ymfm] sample_rate(8MHz)=%u rom=%zu\n", chip.sample_rate(8000000), rom.size());
    chip.reset();

    char op[8];
    while (std::fscanf(seq, "%7s", op) == 1) {
        if (op[0] == 'w') {
            unsigned off, data;
            if (std::fscanf(seq, "%u %u", &off, &data) != 2) break;
            chip.write(off, (uint8_t)data);
        } else if (op[0] == 'g') {
            unsigned long n;
            if (std::fscanf(seq, "%lu", &n) != 1) break;
            ymfm::ym2610::output_data o;
            for (unsigned long i = 0; i < n; i++) {
                chip.generate(&o, 1);
                int32_t pair[2] = { o.data[0], o.data[1] };
                std::fwrite(pair, sizeof(int32_t), 2, out);
                if (out2) {
                    int32_t ssg = o.data[2];
                    std::fwrite(&ssg, sizeof(int32_t), 1, out2);
                }
            }
        }
    }
    std::fclose(seq);
    std::fclose(out);
    if (out2) std::fclose(out2);
    return 0;
}
