"""Extract the AXI memory path from a Quartus build for Verilator."""
from pathlib import Path
import re

system = Path("baseline_top/synth/baseline_top.v").read_text()
board = Path("baseline_a55.sv").read_text()


def instance(name):
    match = re.search(r"^\s*\w+\s+" + name + r" \(.*?^\s*\);", system, re.M | re.S)
    if not match:
        raise ValueError(f"Missing {name} in baseline_top")
    return match.group()


# Keep the generated clock and reset wiring, interconnect and both AXI
# bridges. Replace the HPS and the video DMA master with traffic sources.
interconnect = re.search(r"(\w+)_shared_axi_s0_awid;", system)
paths = [instance(n) for n in ("shared_axi", "video_axi", "video_reset", interconnect[1])]
paths.append(system[system.index("altera_reset_controller #("):system.rindex("endmodule")])
logic = "\n".join(paths)
logic = re.sub(r"//.*", "", logic)
print("`timescale 1ns/1ps\nmodule tb;")
print("logic clk = 0, reset_n = 0, calibrated = 0;")
print("wire video_reset_n;")
for a, b in [("u_shell_subsys_system_clock_clk", "clk"),
             ("u_shell_subsys_system_reset_n_reset", "reset_n"),
             ("lpddr4b_s0_axi4_ctrl_ready_reset", "calibrated"),
             ("video_reset_n_reset_n", "video_reset_n")]:
    logic = logic.replace(a + ")", b + ")")
for width, name in re.findall(r"\bwire\s*(\[\d+:0\])?\s*(\w+)\s*;", system):
    if "(" + name + ")" in logic or "(~" + name + ")" in logic:
        if name.startswith("u_fabric_subsys_h2f_mem_"):
            port = name.removeprefix("u_fabric_subsys_h2f_mem_")
            logic = logic.replace("(" + name + ")", "(cpu_" + port + ")")
            print(f"logic {width} cpu_{port};")
        else:
            print(f"wire {width} {name};")

# Reuse the board's actual port connections and ID queues. In particular
# the response strobes and RLAST must reach the correct queue.
for direction, width, name in re.findall(
        r"(input|output)\s+wire\s*(\[\d+:0\])?\s*((?:shared|ram|hdmi_mem)_\w+)\b", system):
    if name.startswith("hdmi_mem_"):
        print(f"logic {width} {name};")
    elif name.startswith("ram_"):
        print(f"logic {width} {name};")
        if direction == 'input':
            expr = re.search(r"\." + name + r"\s*\((.*?)\)", board)[1]
            if expr != name:
                print(f"assign {name} = {expr};")
    else:
        wire = re.search(r"\." + name + r"\s*\((.*?)\)", board)[1]
        if wire == name:
            print(f"wire {width} {name};")
        else:
            logic = logic.replace("(" + name + ")", "(" + wire + ")")
print(logic)
for name in ("read_ids", "write_ids"):
    queue = re.search(r"axi_id_queue " + name + r" \(.*?\);", board, re.S)
    if not queue:
        raise ValueError(f"Missing {name} in board")
    print(queue[0].replace("sys_clk_100", "clk"))
print('`include "traffic.svh"\nendmodule')

# The generated synchronous FIFO uses a single-clock dual-port RAM
# with a registered read address. Model just that primitive.
fifo = next(Path("baseline_top").glob("altera_avalon_sc_fifo*/synth/*.v")).read_text()
params, ports = fifo.split("altera_syncram # (")[1].split("altera_syncram_component (")


def names(text):
    return re.findall(r"^\s*\.(\w+)\s*\(", text, re.M)


types = {"q_b": "output logic [width_b-1:0]", "q_a": "output logic [width_a-1:0]",
         "data_a": "input [width_a-1:0]", "data_b": "input [width_b-1:0]",
         "address_a": "input [widthad_a-1:0]", "address_b": "input [widthad_b-1:0]",
         "eccstatus": "output logic", "eccencparity": "input [7:0]"}
print("module altera_syncram #(" + ",".join("parameter " + n + "=1" for n in names(params)) + ") (")
print(",".join(types.get(n, "input") + " " + n for n in names(ports.split(");")[0])) + ");")
print("""
logic [width_a-1:0] mem [0:numwords_a-1];
always @(posedge clock0) begin
    if (wren_a) mem[address_a] <= data_a;
    q_b <= mem[address_b];
end
endmodule
""")
