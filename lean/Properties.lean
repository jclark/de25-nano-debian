import Check
open HDLCD

/-! Properties of the extracted implementation, against the driver contract.
    The bindings in Check are generated on every run from SystemVerilog. -/

theorem stalledRequest (s : Burst) (live : s.mem_reset_n = 1)
    (waiting : s.req_valid = 1) (stall : s.req_ready = 0) :
    (rtlBurst s).req_valid = 1 ∧ (rtlBurst s).req_word = s.req_word ∧
    (rtlBurst s).req_beats = s.req_beats := by
  simp only [rtlBurst]
  bv_decide

/-- A newly issued request on a nonempty row, observed through the
    extracted AXI adapter. Bytes past the last beat may start a new page. -/
theorem issuedBurst (s : Burst) (idle : s.req_valid = 0) (row : s.words_left ≠ 0)
    (issue : (rtlBurst s).req_valid = 1) (resp : BitVec 2) :
    let pins := rtlDma { req_word := (rtlBurst s).req_word, req_beats := (rtlBurst s).req_beats,
                         m_axi_rresp := resp }
    pins.m_axi_arsize = 5 ∧ pins.m_axi_arburst = 1 ∧ pins.m_axi_rready = 1 ∧
    pins.m_axi_araddr.extractLsb' 0 5 = 0 ∧ pins.m_axi_arlen < 16 ∧
    (pins.m_axi_araddr.extractLsb' 0 12).zeroExtend 13 +
      (((pins.m_axi_arlen.zeroExtend 13 + 1) <<< 5) : BitVec 13) ≤ 4096 := by
  simp only [rtlBurst, rtlDma] at *
  bv_decide

/-- When a newly issued burst finishes a row, advance by exactly the
    programmed pitch, including for unaligned and padded rows. -/
theorem nextRow (s : Burst) (idle : s.req_valid = 0) (more : s.rows_left > 1)
    (issue : (rtlBurst s).req_valid = 1)
    (last : (rtlBurst s).req_beats.zeroExtend 10 = s.words_left) :
    (rtlBurst s).row_addr = s.row_addr + s.pitch ∧
    (rtlBurst s).next_addr = (s.row_addr + s.pitch).extractLsb' 5 27 ∧
    (rtlBurst s).rows_left + 1 = s.rows_left := by
  simp only [rtlBurst] at *
  bv_decide

/-- The driver's probe masks off the hardware revision. -/
theorem probe (s : Reg) (port : s.address = 0) (live : s.reset_n = 1) (read : s.read = 1) :
    (rtlReg s).readdatavalid = 1 ∧ (rtlReg s).readdata.extractLsb' 16 16 = 0x1cdc := by
  simp only [rtlReg]
  bv_decide

/-- Masked interrupt status and the physical interrupt agree. -/
theorem statusIRQ (s : Reg) (status : s.address = 0x01c) :
    ((rtlReg s).irq = 1 ↔ (rtlReg s).readdata ≠ 0) := by
  simp only [rtlReg, status]
  bv_decide

/-- A simultaneous acknowledgement cannot lose a new device event. -/
theorem preserveEvents (s : Reg) (live : s.reset_n = 1) :
    (rtlReg s).raw &&& s.events = s.events := by
  simp only [rtlReg, live]
  bv_decide

/-- A backpressured write response closes both write channels. -/
theorem stalledWrite (s : Lite) (live : s.reset_n = 1)
    (valid : s.s_axi_bvalid = 1) (waitB : s.s_axi_bready = 0) :
    (rtlLite s).s_axi_bvalid = 1 ∧ (rtlLite s).s_axi_awready = 0 ∧
    (rtlLite s).s_axi_wready = 0 := by
  simp only [rtlLite]
  bv_decide

/-- The one-cycle register port has no second response pending while
    the previous payload is stalled. The adapter must keep it stable. -/
theorem stalledRead (s : Lite) (live : s.reset_n = 1)
    (valid : s.s_axi_rvalid = 1) (waitR : s.s_axi_rready = 0)
    (noSecond : s.readdatavalid = 0) :
    (rtlLite s).s_axi_rvalid = 1 ∧ (rtlLite s).s_axi_arready = 0 ∧
    (rtlLite s).s_axi_rdata = s.s_axi_rdata := by
  simp only [rtlLite]
  bv_decide

/-- In either AW/W order the first complete buffered pair is presented
    to the registers exactly once, with byte strobes intact. -/
theorem commitWrite (s : Lite) (live : s.reset_n = 1)
    (addr : s.have_aw = 1) (data : s.have_w = 1) :
    (rtlLite s).write = 1 ∧ (rtlLite s).read = 0 ∧ (rtlLite s).address = s.awaddr ∧
    (rtlLite s).writedata = s.writedata ∧ (rtlLite s).byteenable = s.byteenable ∧
    (rtlLite s).have_aw = 0 ∧ (rtlLite s).have_w = 0 ∧ (rtlLite s).s_axi_bvalid = 1 := by
  simp only [rtlLite]
  bv_decide

/-- Neither half of a write alone can change the device. -/
theorem incompleteWrite (s : Lite) (half : s.have_aw = 0 ∨ s.have_w = 0) :
    (rtlLite s).write = 0 := by
  simp only [rtlLite]
  bv_decide

/-- A full-word register access at the AXI adapter's downstream port. -/
def access (s : RegState) (action : Action) (events : BitVec 4 := 0) : RegStep :=
  let pins : Reg := { toRegState := s, events, reset_n := 1, read := 0, write := 0,
                       byteenable := 15, address := 0, writedata := 0 }
  rtlReg <| match action with
  | .write r v => { pins with write := 1, address := BitVec.ofNat 10 r, writedata := BitVec.ofNat 32 v }
  | .read r _ => { pins with read := 1, address := BitVec.ofNat 10 r }
  | _ => pins

def perform (s : RegState) (a : Action) := (access s a).toRegState

set_option maxRecDepth 8192
set_option maxHeartbeats 4000000

/-- Apply the driver's actual transaction order from any starting state. -/
theorem publish (s : RegState) (p : Plane) (height : Nat) :
    let out := (p.program height).foldl perform s
    out.fb_base = BitVec.ofNat 32 p.base ∧ out.line_length = BitVec.ofNat 32 p.pitch ∧
    out.line_pitch = BitVec.ofNat 32 p.pitch ∧ out.line_count = BitVec.ofNat 32 (height-1) := by
  simp only [Plane.program, List.foldl_cons, List.foldl_nil, perform, access, rtlReg]
  bv_decide

/-- An event arriving during the acknowledge is still pending. IRQ drops
    after acknowledging all masked events when no new ones arrive. -/
theorem acknowledge (s : RegState) (events : BitVec 4) :
    let r := access s (.read 0x1c 0)
    let after := (access r.toRegState (.write 0x14 r.readdata.toNat) events).toRegState
    (access after (.read 0x1c 0)).readdata = (events &&& s.mask).zeroExtend 32 := by
  simp only [access, rtlReg, BitVec.ofNat_toNat]
  bv_decide

theorem displayEnable (s : Pixel) :
    (rtlPixel s).vid_de = 1 ↔ s.pix_rst = 0 ∧ s.hcnt < s.timing_p2.extractLsb' 64 16 ∧
    s.vcnt < s.timing_p2.extractLsb' 0 16 := by
  simp only [rtlPixel]
  bv_decide

/-- Staging writes, reads and unrelated activity cannot disturb a live plane. -/
theorem stablePlane (s : Reg) (live : s.reset_n = 1)
    (hold : s.write = 0 ∨ s.address &&& 0x3fc ≠ 0x100 ∨ s.byteenable = 0) :
    (rtlReg s).fb_base = s.fb_base ∧ (rtlReg s).line_length = s.line_length ∧
    (rtlReg s).line_count = s.line_count ∧ (rtlReg s).line_pitch = s.line_pitch := by
  simp only [rtlReg]
  bv_decide

/-- Re-enabling VSYNC cannot deliver an edge accumulated while masked.
    The other mask bits survive the driver's read-modify-write. -/
theorem unmask (s : RegState) (masked : s.mask &&& 4 = 0) (e : BitVec 4) :
    let r := access s (.read 0x18 0)
    let enable := Action.write 0x18 (r.readdata ||| 4).toNat
    let after := (access r.toRegState enable e).toRegState
    after.mask = s.mask ||| 4 ∧
    (access after (.read 0x1c 0)).readdata &&& 4 = (e.zeroExtend 32 &&& 4) := by
  simp only [access, rtlReg, BitVec.ofNat_toNat]
  bv_decide

theorem commandReadback (s : RegState) (cmd : BitVec 1) :
    let after := perform s (.write 0x230 cmd.toNat)
    after.enable = cmd ∧ (access after (.read 0x230 0)).readdata = cmd.zeroExtend 32 := by
  simp only [perform, access, rtlReg, BitVec.ofNat_toNat]
  bv_decide

/-- At the event that reaches Linux there is no stalled address or
    outstanding response for the retiring buffer. -/
theorem drained (s : Burst) (latch : (rtlBurst s).events &&& 4 ≠ 0) :
    s.req_valid = 0 ∧ s.outstanding = 0 ∧ s.rsp_valid = 0 := by
  simp only [rtlBurst] at latch
  bv_decide
