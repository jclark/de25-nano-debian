// Only the pins of hdlcd_axi are visible here. The Linux callbacks block
// on each MMIO operation while the display and memory keep running.
#include "Vhdlcd_axi.h"
#include <cstdio>
#include <string>
#include <deque>
#include <stdexcept>

extern "C" {
void start(unsigned, unsigned, unsigned, unsigned, int);
void arm_flip();
void finish_flip(unsigned);
void service();
void stop();
}

static Vhdlcd_axi d;
static std::deque<unsigned> reads;
static unsigned cycles, pixels;
static bool capture;

static void require(bool ok, const char *why) {
    if (!ok) throw std::runtime_error(why);
}

static unsigned byteAt(unsigned addr) {
    return (addr ^ (addr >> 7) ^ (addr >> 15) ^ (addr >> 23)) & 255;
}

static void tick() {
    require(++cycles < 200000, "timeout waiting for AXI or video");
    d.m_axi_arready = cycles % 3 != 0;
    d.m_axi_rvalid = !reads.empty() && cycles % 7 != 0;
    if (d.m_axi_rvalid) {
        for (unsigned i = 0; i < 8; ++i) {
            unsigned word = 0;
            for (unsigned j = 0; j < 4; ++j)
                word |= byteAt(reads.front() + 4*i + j) << (8*j);
            d.m_axi_rdata[i] = word;
        }
    }
    d.eval();
    require(d.m_axi_rready, "memory response blocked");
    if (d.m_axi_rvalid) {
        reads.pop_front();
        std::puts("B");
    }
    if (d.m_axi_arvalid && d.m_axi_arready) {
        std::printf("D %u %u %u %u\n", d.m_axi_araddr, d.m_axi_arlen + 1,
                    d.m_axi_arsize, d.m_axi_arburst);
        for (unsigned i = 0; i <= d.m_axi_arlen; ++i)
            reads.push_back(d.m_axi_araddr + 32*i);
    }
    d.clk = 1; d.eval();
    d.clk = 0; d.eval();
    // Two memory clocks per pixel, deterministic service with AXI stalls.
    if (cycles % 2 == 0) {
        d.pix_clk = 1; d.eval();
        if (capture && (d.vid_de || pixels)) {
            std::printf("P %u %u %u %u\n", d.vid_de, d.vid_hs, d.vid_vs, d.vid_d);
            ++pixels;
        }
        d.pix_clk = 0; d.eval();
    }
}

extern "C" void observe(char kind, unsigned value) {
    std::printf("%c %u\n", kind, value);
}

extern "C" void bus_write(unsigned addr, unsigned value) {
    require(addr < 1024 && addr % 4 == 0, "invalid register");
    d.s_axi_awaddr = addr;
    d.s_axi_wdata = value;
    d.s_axi_wstrb = 15;
    d.s_axi_awvalid = d.s_axi_wvalid = 1;
    do {
        d.eval();
        bool a = d.s_axi_awready, w = d.s_axi_wready;
        tick();
        if (a) d.s_axi_awvalid = 0;
        if (w) d.s_axi_wvalid = 0;
    } while (d.s_axi_awvalid || d.s_axi_wvalid);
    while (!d.s_axi_bvalid) tick();
    require(!d.s_axi_bresp, "AXI write error");
    std::printf("W %u %u\n", addr, value);
    d.s_axi_bready = 1; tick(); d.s_axi_bready = 0;
}

extern "C" unsigned bus_read(unsigned addr) {
    require(addr < 1024 && addr % 4 == 0, "invalid register");
    d.s_axi_araddr = addr;
    d.s_axi_arvalid = 1;
    d.eval();
    while (!d.s_axi_arready) tick();
    tick();
    d.s_axi_arvalid = 0;
    while (!d.s_axi_rvalid) tick();
    require(!d.s_axi_rresp, "AXI read error");
    unsigned data = d.s_axi_rdata;
    std::printf("R %u %u\n", addr, data);
    d.s_axi_rready = 1; tick(); d.s_axi_rready = 0;
    return data;
}

static void runUntil(unsigned target) {
    while (pixels < target) {
        tick();
        if (d.irq) {
            observe('I', pixels);
            service();
            require(!d.irq, "IRQ still asserted after acknowledgement");
        }
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    require(argc == 5 || argc == 6, "width height polarities kHz [delay]");
    unsigned w = std::stoul(argv[1]), h = std::stoul(argv[2]), flags = std::stoul(argv[3]);
    for (int n = 0; n < 8; ++n) tick();
    d.reset_n = d.pix_ready = 1;
    capture = true;
    start(w, h, flags, 4*w + 16, std::stoi(argv[4]));
    runUntil(w);
    arm_flip();
    // A preempted task can miss the latch between atomic_begin and atomic_update.
    if (argc == 6) runUntil(h*(w+32) + 24);
    finish_flip(4*w + 28);
    runUntil(2*(w+32)*(h+9));
    capture = false;
    stop();
    for (unsigned i = 0; i < 64; ++i) tick();
    require(!d.vid_de && !d.irq && reads.empty() && !d.m_axi_arvalid, "did not stop");
    d.final();
}
