import Check
open HDLCD

/-! Properties of the extracted implementation, via the step equalities. -/

theorem stalledRequest (s : Burst) (live : s.mem_reset_n = 1)
    (waiting : s.req_valid = 1) (stall : s.req_ready = 0) :
    (rtlBurst s).req_valid = 1 ∧ (rtlBurst s).req_word = s.req_word ∧
    (rtlBurst s).req_beats = s.req_beats := by
  rw [checkBurst]
  exact held s live waiting stall

/-- A newly issued request on a nonempty row, observed through the
    extracted AXI adapter. Bytes past the last beat may start a new page. -/
theorem issuedBurst (s : Burst) (idle : s.req_valid = 0) (row : s.words_left ≠ 0)
    (issue : (rtlBurst s).req_valid = 1) (resp : BitVec 2) :
    let pins := rtlDma ⟨(rtlBurst s).req_word, (rtlBurst s).req_beats, resp⟩
    pins.m_axi_araddr.extractLsb' 0 5 = 0 ∧ pins.m_axi_arlen < 16 ∧
    (pins.m_axi_araddr.extractLsb' 0 12).zeroExtend 13 +
      (((pins.m_axi_arlen.zeroExtend 13 + 1) <<< 5) : BitVec 13) ≤ 4096 := by
  simp only [checkBurst, checkDma] at *
  apply page
  all_goals
    simp only [burstStep] at *
    bv_decide

/-- Masked interrupt status and the physical interrupt agree. -/
theorem statusIRQ (s : Reg) (status : s.address = 0x01c) :
    ((rtlReg s).irq = 1 ↔ (rtlReg s).readdata ≠ 0) := by
  simp only [checkReg, regStep, readReg, status]
  bv_decide

/-- A simultaneous acknowledgement cannot lose a new device event. -/
theorem preserveEvents (s : Reg) (live : s.reset_n = 1) :
    (rtlReg s).raw &&& s.events = s.events := by
  simp only [checkReg, regStep, live]
  bv_decide

/-- A backpressured write response closes both write channels. -/
theorem stalledWrite (s : Lite) (live : s.reset_n = 1)
    (valid : s.s_axi_bvalid = 1) (waitB : s.s_axi_bready = 0) :
    (rtlLite s).s_axi_bvalid = 1 ∧ (rtlLite s).s_axi_awready = 0 ∧
    (rtlLite s).s_axi_wready = 0 := by
  simp only [checkLite, liteStep]
  bv_decide

/-- The one-cycle register port has no second response pending while
    the previous payload is stalled. The adapter must keep it stable. -/
theorem stalledRead (s : Lite) (live : s.reset_n = 1)
    (valid : s.s_axi_rvalid = 1) (waitR : s.s_axi_rready = 0)
    (noSecond : s.readdatavalid = 0) :
    (rtlLite s).s_axi_rvalid = 1 ∧ (rtlLite s).s_axi_arready = 0 ∧
    (rtlLite s).s_axi_rdata = s.s_axi_rdata := by
  simp only [checkLite, liteStep]
  bv_decide

/-- In either AW/W order the first complete buffered pair is presented
    to the registers exactly once, with byte strobes intact. -/
theorem commitWrite (s : Lite) (live : s.reset_n = 1)
    (addr : s.have_aw = 1) (data : s.have_w = 1) :
    (rtlLite s).write = 1 ∧ (rtlLite s).read = 0 ∧ (rtlLite s).address = s.awaddr ∧
    (rtlLite s).writedata = s.writedata ∧ (rtlLite s).byteenable = s.byteenable ∧
    (rtlLite s).have_aw = 0 ∧ (rtlLite s).have_w = 0 ∧ (rtlLite s).s_axi_bvalid = 1 := by
  simp only [checkLite, liteStep]
  bv_decide

/-- A full-word FB_BASE write takes length, count and pitch together. -/
theorem commitPlane (s : Reg) (live : s.reset_n = 1) (write : s.write = 1)
    (base : s.address = 0x100) (full : s.byteenable = 15) :
    (rtlReg s).fb_base = s.writedata ∧ (rtlReg s).line_length = s.mode0 ∧
    (rtlReg s).line_count = s.mode1 ∧ (rtlReg s).line_pitch = s.mode2 := by
  simp only [checkReg, regStep, merge]
  bv_decide
