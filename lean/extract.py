"""Translate the checked cones of Yosys JSON into Lean BitVec equations.

Only unsigned two-state cells with known widths are accepted. Slices and
concatenations are reconstructed from Yosys's least-significant-bit-first
wire lists. Unknown drivers, arithmetic widths or cells fail the check.
"""
import json
import re
import sys

modules = json.load(sys.stdin)["modules"]
top = modules["hdlcd_axi"]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def field(name):
    return re.sub(r"mode\[(\d+)\]", r"mode\1", name)


class Cone:
    def __init__(self, module, clock="clk", selected=None):
        self.used = {}
        self.nets = {k: v["bits"] for k, v in module["netnames"].items()}
        self.sources = {}
        self.drivers = {}
        self.flops = {}
        self.lines = []
        for name, port in module["ports"].items():
            if port["direction"] == "input":
                self.source(name)
        for cell in module["cells"].values():
            wires = cell["connections"]
            if cell["type"] == "$dff":
                name, = [n for n, bits in self.nets.items()
                         if bits == wires["Q"] and not n.startswith("$")]
                self.source(name)
                if selected is None or name in selected:
                    require(wires["CLK"] == self.nets[clock] and
                            int(cell["parameters"]["CLK_POLARITY"], 2) == 1, "unexpected clock")
                    self.flops[name] = wires["D"]
            elif "Y" in wires:
                for bit in wires["Y"]:
                    self.drivers[bit] = cell
        if selected is not None:
            require(set(self.flops) == set(selected), "missing state bits")

    def bind(self, bits, expr):
        for i, bit in enumerate(bits):
            require(isinstance(bit, int) and bit not in self.sources, f"driver of {bit}")
            self.sources[bit] = (expr, i, len(bits))

    def source(self, name):
        self.bind(self.nets[name], "s." + field(name))

    def word(self, bits):
        # Coalesce contiguous bits of a wire into a single slice.
        terms = []
        while bits:
            b = bits[0]
            n = 1
            if isinstance(b, str):
                while n < len(bits) and isinstance(bits[n], str):
                    n += 1
                value = int("".join(reversed(bits[:n])), 2)
                term = f"{value}#{n}"
            else:
                if b not in self.sources:
                    self.cell(self.drivers[b])
                term, low, width = self.sources[b]
                if term.startswith("s."):
                    self.used[term[2:]] = width
                while n < len(bits) and self.sources.get(bits[n]) == (term, low+n, width):
                    n += 1
                if n != width:
                    term = f"(BitVec.extractLsb' {low} {n} {term})"
            terms.append(term)
            bits = bits[n:]
        if len(terms) == 1:
            return terms[0]
        return "(" + " ++ ".join(reversed(terms)) + ")"

    def cell(self, cell):
        op, port = cell["type"], cell["connections"]
        widths = {k: len(v) for k, v in port.items()}
        for k in ("A_SIGNED", "B_SIGNED"):
            if op == "$shiftx" and k == "B_SIGNED":
                # A variable part-select. Every shift must be nonnegative
                # and in bounds, including the largest possible pixel lane.
                maximum = sum(1 << i for i, bit in enumerate(port["B"]) if bit != "0")
                require(port["B"][-1] == "0" and maximum + widths["Y"] <= widths["A"],
                        "out-of-bounds part-select")
                continue
            require(int(cell["parameters"].get(k, "0"), 2) == 0, "signed operation")
        a = self.word(port["A"])
        b = self.word(port["B"]) if "B" in port else None
        w = widths["Y"]
        binary = {"$add": "+", "$sub": "-", "$and": "&&&", "$or": "|||",
                  "$logic_and": "&&&", "$logic_or": "|||", "$xor": "^^^"}
        if op == "$mux" and widths["S"] == 1 and widths["A"] == widths["B"] == w:
            expr = f'if {self.word(port["S"])} == 1 then {b} else {a}'
        elif op in binary and widths["A"] == widths["B"] == w:
            require(not op.startswith("$logic") or w == 1, "wide logical operation")
            expr = f"{a} {binary[op]} {b}"
        elif op == "$not" and widths["A"] == w:
            expr = f"~~~{a}"
        elif op == "$logic_not" and w == 1:
            expr = f"if {a} == 0#{widths['A']} then 1 else 0"
        elif op in ("$reduce_bool", "$reduce_or") and w == 1:
            expr = f"if {a} == 0#{widths['A']} then 0 else 1"
        elif op in ("$eq", "$lt", "$ge", "$le") and widths["A"] == widths["B"] and w == 1:
            cmp = {"$eq": "==", "$lt": "<", "$ge": "≥", "$le": "≤"}[op]
            expr = f"if {a} {cmp} {b} then 1 else 0"
        elif op == "$shiftx":
            expr = f"BitVec.extractLsb' 0 {w} ({a} >>> {b})"
        else:
            raise ValueError((op, widths))
        name = f"n{len(self.lines)}"
        self.lines.append(f"  let {name} : BitVec {w} := {expr}")
        self.bind(port["Y"], name)

    def emit(self, kind, pins, equations=None):
        outputs = {n: self.nets[n] for n in pins}
        outputs.update(self.flops)
        outputs.update(equations or {})
        fields = [f"    {field(n)} := {self.word(bits)}" for n, bits in outputs.items()]
        # The tool supplies all flop names, widths and wiring. The contract
        # knows none of them. Only proofs in Properties.lean use this binding.
        if self.flops:
            print(f"structure {kind}State where")
            for n, bits in self.flops.items():
                print(f"  {field(n)} : BitVec {len(bits)}")
                self.used.pop(field(n), None)
        parent = f" extends {kind}State" if self.flops else ""
        print(f"structure {kind}{parent} where")
        for n, width in sorted(self.used.items()):
            print(f"  {n} : BitVec {width}")
        print(f"structure {kind}Step{parent} where")
        for n, bits in outputs.items():
            if n not in self.flops:
                print(f"  {field(n)} : BitVec {len(bits)}")
        print(f"def rtl{kind} (s : {kind}) : {kind}Step :=")
        print(*self.lines, sep="\n")
        print("  {\n" + "\n".join(fields) + " }\n")


print("import Interface\nopen HDLCD\nset_option maxRecDepth 8192\nset_option maxHeartbeats 4000000")
dma = Cone(top)
for name in ("req_word", "req_beats"):
    dma.source(name)

# Check the hierarchical connections too. In particular a wrapped or
# swapped signal at a module boundary must not disappear from the proof.
mapping = {"mem_clk": "clk", "mem_reset_n": "reset_n", "req_ready": "m_axi_arready",
           "req_valid": "m_axi_arvalid", "rsp_valid": "m_axi_rvalid", "rsp_data": "m_axi_rdata"}
for instance in ("control", "regs", "u_video_scanout"):
    unit = top["cells"][instance]
    for pin, bits in unit["connections"].items():
        if pin != "rsp_error":
            require(bits == dma.nets[mapping.get(pin, pin)], f"wiring: {instance}.{pin}")
dma.emit("Dma", ["m_axi_araddr", "m_axi_arlen", "m_axi_arsize", "m_axi_arburst", "m_axi_rready"],
         {"rsp_error": top["cells"]["u_video_scanout"]["connections"]["rsp_error"]})
lite = Cone(modules[top["cells"]["control"]["type"]])
lite.emit("Lite", ["s_axi_awready", "s_axi_wready", "s_axi_arready", "s_axi_bresp", "s_axi_rresp",
                   "read", "write", "address"])
regs = Cone(modules[top["cells"]["regs"]["type"]])
regs.emit("Reg", ["irq"])

video = modules[top["cells"]["u_video_scanout"]["type"]]
pixel = Cone(video, "pix_clk", ["hcnt", "vcnt", "vid_de", "vid_hs", "vid_vs", "vid_d"])
pixel.source("pix_rst")
pixel.emit("Pixel", ["dbg_bad"])
burst = Cone(video, "mem_clk", ["req_beats", "req_valid", "req_word", "outstanding",
                                "row_addr", "next_addr", "words_left", "rows_left"])
burst.emit("Burst", ["count", "events"])
