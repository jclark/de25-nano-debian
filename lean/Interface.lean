import Std

/-! One-cycle contracts for the reusable HDLCD interface. Each argument
    contains current pins and state. A result gives current combinational
    outputs and the state after the rising edge. All words wrap at their
    hardware widths. See check.sh for the comparison against RTL. -/
namespace HDLCD

abbrev Bit := BitVec 1
abbrev Word := BitVec 32

structure LiteState where
  have_aw : Bit
  have_w : Bit
  have_ar : Bit
  reading : Bit
  awaddr : BitVec 10
  araddr : BitVec 10
  writedata : Word
  byteenable : BitVec 4
  s_axi_bvalid : Bit
  s_axi_rvalid : Bit
  s_axi_rdata : Word

structure Lite extends LiteState where
  reset_n : Bit
  s_axi_awaddr : BitVec 10
  s_axi_araddr : BitVec 10
  s_axi_awvalid : Bit
  s_axi_wvalid : Bit
  s_axi_arvalid : Bit
  s_axi_wdata : Word
  s_axi_wstrb : BitVec 4
  s_axi_bready : Bit
  s_axi_rready : Bit
  readdata : Word
  readdatavalid : Bit

structure LiteStep extends LiteState where
  s_axi_awready : Bit
  s_axi_wready : Bit
  s_axi_arready : Bit
  s_axi_bresp : BitVec 2
  s_axi_rresp : BitVec 2
  read : Bit
  write : Bit
  address : BitVec 10

/-- Each channel owns one slot. A complete write has priority over a
    read. A half-write does not block reads. Keep stalled responses. -/
def liteStep (s : Lite) : LiteStep :=
  let aw := s.reset_n &&& ~~~(s.have_aw ||| s.s_axi_bvalid)
  let w := s.reset_n &&& ~~~(s.have_w ||| s.s_axi_bvalid)
  let ar := s.reset_n &&& ~~~(s.have_ar ||| s.reading ||| s.s_axi_rvalid)
  let put := s.have_aw &&& s.have_w
  let get := s.have_ar &&& ~~~put
  let ta := aw &&& s.s_axi_awvalid
  let td := w &&& s.s_axi_wvalid
  let tr := ar &&& s.s_axi_arvalid
  { s_axi_awready := aw, s_axi_wready := w, s_axi_arready := ar
    s_axi_bresp := 0, s_axi_rresp := 0
    read := get, write := put
    address := if put == 1 then s.awaddr else s.araddr
    have_aw := s.reset_n &&& ((s.have_aw &&& ~~~put) ||| ta)
    have_w := s.reset_n &&& ((s.have_w &&& ~~~put) ||| td)
    have_ar := s.reset_n &&& ((s.have_ar &&& ~~~get) ||| tr)
    reading := s.reset_n &&& ~~~s.readdatavalid &&& (s.reading ||| get)
    awaddr := if ta == 1 then s.s_axi_awaddr else s.awaddr
    araddr := if tr == 1 then s.s_axi_araddr else s.araddr
    writedata := if td == 1 then s.s_axi_wdata else s.writedata
    byteenable := if td == 1 then s.s_axi_wstrb else s.byteenable
    s_axi_bvalid := s.reset_n &&& (put ||| (s.s_axi_bvalid &&& ~~~s.s_axi_bready))
    s_axi_rvalid := s.reset_n &&& (s.readdatavalid ||| (s.s_axi_rvalid &&& ~~~s.s_axi_rready))
    s_axi_rdata := if s.reset_n &&& s.readdatavalid == 1 then s.readdata else s.s_axi_rdata }

structure Dma where
  req_word : BitVec 27
  req_beats : BitVec 5
  m_axi_rresp : BitVec 2

structure DmaStep where
  m_axi_araddr : Word
  m_axi_arlen : BitVec 8
  m_axi_arsize : BitVec 3
  m_axi_arburst : BitVec 2
  m_axi_rready : Bit
  rsp_error : Bit

/-- Read full 32-byte beats, always accept replies and flag non-OKAY. -/
def dmaStep (s : Dma) : DmaStep :=
  { m_axi_araddr := s.req_word.zeroExtend 32 <<< 5
    m_axi_arlen := s.req_beats.zeroExtend 8 - 1
    m_axi_arsize := 5, m_axi_arburst := 1, m_axi_rready := 1
    rsp_error := if s.m_axi_rresp == 0 then 0 else 1 }

/-- The default reader splits at 16-beat boundaries. Its encoded burst
    cannot wrap to the next AXI page, even on the last page of memory. -/
theorem page (s : Dma) (pos : 0 < s.req_beats)
    (fits : (s.req_word.extractLsb' 0 4).zeroExtend 5 + s.req_beats ≤ 16)
    (limit : s.req_beats ≤ 16) :
    (dmaStep s).m_axi_araddr.extractLsb' 0 5 = 0 ∧
    (dmaStep s).m_axi_arlen < 16 ∧
    ((dmaStep s).m_axi_araddr.extractLsb' 0 12).zeroExtend 13 +
      (((dmaStep s).m_axi_arlen.zeroExtend 13 + 1) <<< 5) ≤ 4096 := by
  unfold dmaStep
  bv_decide


-- Read-back and active state are separate. Length, count and pitch
-- become active on a framebuffer write. Sync timing changes on start.
structure RegState where
  enable : Bit
  fb_base : Word
  horizontal : BitVec 64
  vertical : BitVec 64
  line_count : Word
  line_length : Word
  line_pitch : Word
  mask : BitVec 4
  raw : BitVec 4
  polarity : BitVec 2
  readdata : Word
  readdatavalid : Bit
  mode0 : Word  -- 0x104 length
  mode1 : Word  -- 0x108 count
  mode2 : Word  -- 0x10c pitch
  mode3 : Word  -- 0x110 bus
  mode4 : Word  -- 0x200 vsync
  mode5 : Word  -- 0x204 vback
  mode6 : Word  -- 0x208 vactive
  mode7 : Word  -- 0x20c vfront
  mode8 : Word  -- 0x210 hsync
  mode9 : Word  -- 0x214 hback
  mode10 : Word  -- 0x218 hactive
  mode11 : Word  -- 0x21c hfront
  mode12 : Word  -- 0x220 polarities
  mode13 : Word  -- 0x240 format
  mode14 : Word  -- 0x244 red
  mode15 : Word  -- 0x248 green
  mode16 : Word  -- 0x24c blue

structure Reg extends RegState where
  address : BitVec 10
  byteenable : BitVec 4
  events : BitVec 4
  reset_n : Bit
  read : Bit
  write : Bit
  writedata : Word

structure RegStep extends RegState where
  irq : Bit

/-- Replace each selected byte independently. -/
def merge (old value : Word) (strobe : BitVec 4) : Word :=
  let lane := fun (n : Nat) =>
    (if strobe.getLsbD n then value else old).extractLsb' (8*n) 8
  lane 3 ++ lane 2 ++ lane 1 ++ lane 0

/-- Register values are counts minus one. Return the four exclusive
    raster boundaries in pixel clocks or lines, modulo 65536. -/
def timing (active front sync back : Word) : BitVec 64 :=
  let endAt := fun (x : Word) => x.extractLsb' 0 16
  endAt (active + front + sync + back + 4) ++ endAt (active + front + sync + 3) ++
    endAt (active + front + 2) ++ endAt (active + 1)

def readReg (s : Reg) (addr : BitVec 10) : Word :=
  if addr == 0 then 0x1cdc0100
  else if addr == 0x010 then s.raw.zeroExtend 32
  else if addr == 0x018 then s.mask.zeroExtend 32
  else if addr == 0x01c then (s.mask &&& s.raw).zeroExtend 32
  else if addr == 0x100 then s.fb_base
  else if addr == 0x230 then s.enable.zeroExtend 32
  else if addr == 0x104 then s.mode0
  else if addr == 0x108 then s.mode1
  else if addr == 0x10c then s.mode2
  else if addr == 0x110 then s.mode3
  else if addr == 0x200 then s.mode4
  else if addr == 0x204 then s.mode5
  else if addr == 0x208 then s.mode6
  else if addr == 0x20c then s.mode7
  else if addr == 0x210 then s.mode8
  else if addr == 0x214 then s.mode9
  else if addr == 0x218 then s.mode10
  else if addr == 0x21c then s.mode11
  else if addr == 0x220 then s.mode12
  else if addr == 0x240 then s.mode13
  else if addr == 0x244 then s.mode14
  else if addr == 0x248 then s.mode15
  else if addr == 0x24c then s.mode16

  else 0

/-- Events win over clears. On unmasking vblank, only a fresh edge counts.
    Reads sample the old state even if a write or event coincides. -/
def regStep (s : Reg) : RegStep :=
  let addr := s.address &&& 0x3fc
  let rst := s.reset_n == 0
  let wr := s.write == 1
  let low := wr && s.byteenable.getLsbD 0
  let load := fun (a : BitVec 10) (old : Word) =>
    if rst then 0 else if wr && addr == a then merge old s.writedata s.byteenable else old
  let flip := wr && addr == 0x100 && s.byteenable != 0
  let enable := if low && addr == 0x230 then s.writedata.extractLsb' 0 1 else s.enable
  let start := enable == 1 && s.enable == 0
  let mask := if low && addr == 0x018 then s.writedata.extractLsb' 0 4 else s.mask
  let clear := if low && addr == 0x014 then s.writedata.extractLsb' 0 4 else 0
  let discard := (mask &&& ~~~s.mask &&& 4) ||| clear
  { irq := if s.raw &&& s.mask == 0 then 0 else 1
    readdata := readReg s addr
    readdatavalid := s.reset_n &&& s.read
    enable := if rst then 0 else enable
    mask := if rst then 0 else mask
    raw := if rst then 0 else s.events ||| (s.raw &&& ~~~discard)
    fb_base := load 0x100 s.fb_base
    line_length := if rst then 0 else if flip then s.mode0 else s.line_length
    line_count := if rst then 0 else if flip then s.mode1 else s.line_count
    line_pitch := if rst then 0 else if flip then s.mode2 else s.line_pitch
    horizontal := if rst then 0 else if start then timing s.mode10 s.mode11 s.mode8 s.mode9 else s.horizontal
    vertical := if rst then 0 else if start then timing s.mode6 s.mode7 s.mode4 s.mode5 else s.vertical
    polarity := if rst then 0 else if start then s.mode12.extractLsb' 0 2 else s.polarity
    mode0 := load 0x104 s.mode0
    mode1 := load 0x108 s.mode1
    mode2 := load 0x10c s.mode2
    mode3 := load 0x110 s.mode3
    mode4 := load 0x200 s.mode4
    mode5 := load 0x204 s.mode5
    mode6 := load 0x208 s.mode6
    mode7 := load 0x20c s.mode7
    mode8 := load 0x210 s.mode8
    mode9 := load 0x214 s.mode9
    mode10 := load 0x218 s.mode10
    mode11 := load 0x21c s.mode11
    mode12 := load 0x220 s.mode12
    mode13 := load 0x240 s.mode13
    mode14 := load 0x244 s.mode14
    mode15 := load 0x248 s.mode15
    mode16 := load 0x24c s.mode16 }

/-- Observable pixel-side step at the synchronizer and FIFO outputs. -/
structure Pixel where
  pix_rst : Bit
  timing_p2 : BitVec 130
  hcnt : BitVec 16
  vcnt : BitVec 16
  vid_vs : Bit
  rgray : BitVec 13
  wgray_p2 : BitVec 13
  rword : BitVec 256
  px : BitVec 3
  bad : Bit
  ran_out : Bit
  none_late : Bit
  word_ok : Bit

structure PixelStep where
  hcnt : BitVec 16
  vcnt : BitVec 16
  vid_de : Bit
  vid_hs : Bit
  vid_vs : Bit
  vid_d : BitVec 24
  dbg_bad : Bit

def pixelStep (s : Pixel) : PixelStep :=
  let t := fun n => s.timing_p2.extractLsb' n 16
  let hs := s.timing_p2.extractLsb' 129 1
  let vs := s.timing_p2.extractLsb' 128 1
  let rst := s.pix_rst == 1
  let nextLine := s.hcnt + 1 == t 112
  let active := !rst && decide (s.hcnt < t 64) && decide (s.vcnt < t 0)
  let data := if s.px == 0 then s.bad == 0 && s.rgray != s.wgray_p2 && s.none_late == 1
              else s.word_ok == 1
  let lane := (s.rword >>> (s.px.zeroExtend 8 * 32)).extractLsb' 0 24
  let hp := t 80 ≤ s.hcnt ∧ s.hcnt < t 96
  let vp := t 16 - 1 ≤ s.vcnt ∧ s.vcnt < t 32 - 1
  { hcnt := if rst || nextLine then 0 else s.hcnt + 1
    vcnt := if rst then t 0 else if !nextLine then s.vcnt
            else if s.vcnt + 1 == t 48 then 0 else s.vcnt + 1
    vid_de := if active then 1 else 0
    vid_hs := if !rst && decide hp then hs else ~~~hs
    vid_vs := if rst then ~~~vs else if s.hcnt != t 80 then s.vid_vs
              else if vp then vs else ~~~vs
    vid_d := if active && data then lane else 0
    dbg_bad := s.bad ||| s.ran_out }

/-- DMA issue and event contract for the default controller parameters. -/
structure Burst where
  mem_reset_n : Bit
  enable : Bit
  armed : Bit
  pending : Bit
  checking : BitVec 2
  geometry_ok : Bit
  end_addr : BitVec 45
  rows_left : BitVec 13
  words_left : BitVec 10
  next_addr : BitVec 27
  wbin : BitVec 13
  rgray_m2 : BitVec 13
  outstanding : BitVec 13
  req_valid : Bit
  req_ready : Bit
  req_beats : BitVec 5
  req_word : BitVec 27
  rsp_valid : Bit
  rsp_error : Bit
  flush_m2 : Bit
  flush_m3 : Bit
  flush_ack : Bit
  miss_m2 : Bit
  miss_m3 : Bit

structure BurstStep where
  req_word : BitVec 27
  req_valid : Bit
  req_beats : BitVec 5
  outstanding : BitVec 13
  count : BitVec 5
  events : BitVec 4

def burstStep (s : Burst) : BurstStep :=
  let rst := s.mem_reset_n == 0
  let running := s.enable == 1 && s.armed == 1 && s.flush_m2 == 0
  let room := 16 - (s.next_addr.extractLsb' 0 4).zeroExtend 10
  let count := (if room < s.words_left then room else s.words_left).extractLsb' 0 5
  -- Parallel prefix XOR decodes the sampled Gray pointer.
  let g := s.rgray_m2
  let a := g ^^^ (g >>> 1)
  let b := a ^^^ (a >>> 2)
  let c := b ^^^ (b >>> 4)
  let used := s.wbin - (c ^^^ (c >>> 8))
  let reserved := used.zeroExtend 32 + s.outstanding.zeroExtend 32 + s.pending.zeroExtend 32
  let issue := running && s.checking == 0 && s.flush_ack == 0 && s.req_valid == 0 &&
               s.rows_left != 0 && decide (reserved + count.zeroExtend 32 + 2 ≤ 4096)
  let accepted := if s.req_valid &&& s.req_ready == 1 then s.req_beats.zeroExtend 13 else 0
  let done := running && s.rsp_valid == 1 && s.outstanding == 1 &&
              s.req_valid == 0 && s.rows_left == 0
  let invalid := s.checking.getLsbD 1 && (s.geometry_ok == 0 || decide (s.end_addr > 0x100000000))
  let error := invalid || (running && s.rsp_valid == 1 && s.rsp_error == 1)
  let latch := s.flush_m2 == 1 && s.flush_m3 == 1 && s.flush_ack == 0 && s.armed == 0 &&
               s.checking == 0 && s.req_valid == 0 && s.outstanding == 0 && s.rsp_valid == 0
  let flag := fun (p : Bool) => if p then 1#1 else 0#1
  { count := count
    req_valid := if rst then 0 else if issue then 1 else s.req_valid &&& ~~~s.req_ready
    req_beats := if rst then 0 else if issue then count else s.req_beats
    req_word := if rst then 0 else if issue then s.next_addr else s.req_word
    outstanding := if rst then 0 else s.outstanding - s.rsp_valid.zeroExtend 13 + accepted
    events := if rst || s.enable == 0 then 0 else
      (s.miss_m2 &&& ~~~s.miss_m3) ++ flag latch ++ flag error ++ flag done }

theorem held (s : Burst) (live : s.mem_reset_n = 1) (waiting : s.req_valid = 1)
    (stall : s.req_ready = 0) :
    (burstStep s).req_valid = 1 ∧ (burstStep s).req_word = s.req_word ∧
    (burstStep s).req_beats = s.req_beats := by
  simp [burstStep, live, waiting, stall]

end HDLCD
