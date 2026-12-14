import Scanout

/-! Linux HDLCD contract. Coordinates, addresses and durations are natural
numbers. The caller provides progressive timings, a stable byte image,
an accessible DMA window and memory service fast enough for scanout. -/
namespace HDLCD

structure Axis where
  visible : Nat
  front : Nat
  sync : Nat
  back : Nat
  positive : Bool

def Axis.total (a : Axis) := a.visible + a.front + a.sync + a.back

structure Mode where
  h : Axis
  v : Axis
  clockHz : Nat

structure Plane where
  base : Nat
  pitch : Nat

def Plane.row (p : Plane) (y : Nat) := p.base + y * p.pitch
def Plane.addr (p : Plane) (x y : Nat) := p.row y + 4*x

/-- drm_fb_dma_get_gem_addr for linear, single-plane XRGB8888.
    Source coordinates here are in integral pixels. -/
def crop (gem offset pitch x y : Nat) : Plane :=
  ⟨gem + offset + pitch*y + 4*x, pitch⟩

theorem cropAddress (gem offset pitch left top x y : Nat) :
    (crop gem offset pitch left top).addr x y =
    gem + offset + (top+y)*pitch + 4*(left+x) := by
  simp only [crop, Plane.addr, Plane.row, Nat.add_mul, Nat.mul_add, Nat.mul_comm pitch top]
  omega

/-- HDLCD's plane check rejects src_h >= 4096. The window is half-open
    and beat aligned. No padding is required after the last visible byte. -/
def fits (m : Mode) (p : Plane) (lo hi : Nat) : Prop :=
  0 < m.h.visible ∧ m.h.visible ≤ 4096 ∧ 0 < m.v.visible ∧ m.v.visible < 4096 ∧
  4*m.h.visible ≤ p.pitch ∧ lo % 32 = 0 ∧ hi % 32 = 0 ∧ hi ≤ 2^32 ∧
  lo ≤ p.base ∧ p.row (m.v.visible-1) + 4*m.h.visible ≤ hi

/-- DMA may split a row into any legal bursts. Each accepted beat must
    intersect that row. Include partial beats even across a pixel. -/
def rowReads (m : Mode) (p : Plane) (y : Nat) :=
  let start := p.row y
  (List.range (Scanout.beats start (4*m.h.visible))).map fun k => (start/32 + k)*32

def frameReads (m : Mode) (p : Plane) :=
  (List.range m.v.visible).flatMap (rowReads m p)

def legalBurst (addr beats size kind : Nat) : Bool :=
  size == 5 && kind == 1 && addr % 32 == 0 && 0 < beats && beats ≤ 16 &&
  addr % 4096 + 32*beats ≤ 4096

theorem readInWindow {m : Mode} {p : Plane} {lo hi addr : Nat}
    (ok : fits m p lo hi) (read : addr ∈ frameReads m p) :
    lo ≤ addr ∧ addr + 32 ≤ hi := by
  rcases ok with ⟨w, _, _, _, _, l, h, _, start, last⟩
  obtain ⟨y, hy, row⟩ := List.mem_flatMap.mp read
  obtain ⟨k, hk, rfl⟩ := List.mem_map.mp row
  have bound := Scanout.rowFits p.base p.pitch (m.v.visible-1) y (4*m.h.visible) hi last
    (by have := List.mem_range.mp hy; omega)
  have hit := (Scanout.intersects (p.row y) (4*m.h.visible) k (by omega)).mp
    (List.mem_range.mp hk)
  unfold Scanout.wordBytes Plane.row at *
  omega

theorem everyPixelByte {m : Mode} {p : Plane} {x y byte : Nat}
    (hx : x < m.h.visible) (hy : y < m.v.visible) (hb : byte < 4) :
    (p.addr x y + byte) / 32 * 32 ∈ frameReads m p := by
  apply List.mem_flatMap.mpr
  refine ⟨y, List.mem_range.mpr hy, ?_⟩
  apply List.mem_map.mpr
  refine ⟨(p.addr x y + byte)/32 - p.row y/32, List.mem_range.mpr ?_, ?_⟩
  · apply (Scanout.intersects _ _ _ (by omega)).mpr
    unfold Plane.addr Scanout.wordBytes
    omega
  · unfold Plane.addr
    omega

abbrev Memory := Nat → UInt8

def rgb (memory : Memory) (addr : Nat) : Nat :=
  (memory addr).toNat + 256*(memory (addr+1)).toNat + 65536*(memory (addr+2)).toNat

/-- Pin values at a raster coordinate. The vertical pulse changes at the
    leading horizontal sync edge just before the specified line. -/
def Axis.level (a : Axis) (i : Nat) : Bool :=
  decide (a.visible + a.front ≤ i ∧ i < a.visible + a.front + a.sync) == a.positive

structure Sample where
  active : Bool
  hs : Bool
  vs : Bool
  colour : Nat
  deriving BEq, Repr

def sample (m : Mode) (p : Plane) (memory : Memory) (x y : Nat) : Sample :=
  let active := decide (x < m.h.visible ∧ y < m.v.visible)
  let line := if x < m.h.visible + m.h.front then y else y+1
  ⟨active, m.h.level x, m.v.level line, if active then rgb memory (p.addr x y) else 0⟩

/-- Observable Linux MMIO and DRM actions. Writes have all byte lanes enabled. -/
inductive Action where
  | read (reg value : Nat)
  | write (reg value : Nat)
  | clock (hz : Nat)
  | arm
  | vblank
  deriving BEq, Repr

open Action

def product (version : Nat) : Bool := version / 65536 == 0x1cdc

def Plane.program (p : Plane) (height : Nat) : List Action :=
  [write 0x104 p.pitch, write 0x10c p.pitch, write 0x108 (height-1), write 0x100 p.base]

def Axis.program (a : Axis) (reg : Nat) : List Action :=
  let field := fun n => (n + 2^32 - 1) % 2^32
  [write (reg+8) (field a.visible), write (reg+4) (field a.back),
   write (reg+12) (field a.front), write reg (field a.sync)]

def Mode.program (m : Mode) : List Action :=
  [write 0x110 0xf10] ++ m.v.program 0x200 ++ m.h.program 0x210 ++
  [write 0x220 (12 + 2*m.h.positive.toNat + m.v.positive.toNat),
   write 0x240 24, write 0x244 0x810, write 0x248 0x808, write 0x24c 0x800,
   clock m.clockHz, write 0x230 1]

/-- Linux reads masked status, reports VSYNC to DRM, then acknowledges
    just the bits it observed. -/
def service (status : Nat) : List Action :=
  [read 0x01c status] ++ (if status &&& 4 != 0 then [vblank] else []) ++ [write 0x014 status]

/-- At a frame boundary find the last completed FB_BASE write, then
    the pitch in force at that write. Later staging writes are invisible.
    The input is the external transaction history up to the latch. -/
def atVblank (current : Plane) (history : List Action) : Plane :=
  match history.reverse.dropWhile (fun a => match a with
    | .write 0x100 _ => false
    | _ => true) with
  | .write _ base :: earlier =>
    let pitch := earlier.findSome? fun a => match a with
      | .write 0x10c p => some p
      | _ => none
    ⟨base, pitch.getD current.pitch⟩
  | _ => current

theorem programmed (old new : Plane) (height : Nat) (prior : List Action) :
    atVblank old (prior ++ new.program height) = new := by
  simp [atVblank, Plane.program]

/-- An armed event alone does not change the address. -/
theorem earlyVblank (old new : Plane) (height : Nat) :
    atVblank old (arm :: (new.program height).take 3) = old := by
  simp [atVblank, Plane.program]

/-- A frame as observed from outside the IP. Burst boundaries are erased
    after checking AXI legality. The driver can change bytes outside the
    new buffer as soon as the flip completes. -/
structure Frame where
  -- Count accepted beats still owed by memory at the frame boundary.
  previousDue : Nat
  reads : List Nat
  video : Nat → Nat → Sample

def conforms (f : Frame) (m : Mode) (p : Plane) (mem : Memory) : Prop :=
  f.previousDue = 0 ∧ f.reads = frameReads m p ∧
  ∀ x y, x < m.h.total → y < m.v.total → f.video x y = sample m p mem x y

/-- A driver may recycle the old allocation after a *matching* vblank.
    The last FB_BASE must already have been published at the latch.
    The new frame must be wholly inside its own beat-aligned allocation.
    No DMA touches other memory and changes there cannot affect the frame. -/
theorem recycle (m : Mode) (old new : Plane) (prior : List Action)
    (before after : Memory) (f : Frame) {lo hi : Nat}
    (valid : fits m new lo hi)
    (stable : ∀ a, lo ≤ a → a < hi → before a = after a)
    (shown : conforms f m (atVblank old (prior ++ new.program m.v.visible)) before) :
    (∀ a ∈ f.reads, lo ≤ a ∧ a + 32 ≤ hi) ∧ conforms f m new after := by
  rw [programmed] at shown
  obtain ⟨drained, dma, pins⟩ := shown
  refine ⟨fun a h => readInWindow valid (dma ▸ h), drained, dma, ?_⟩
  intro x y hx hy
  rw [pins x y hx hy]
  by_cases active : x < m.h.visible ∧ y < m.v.visible
  · have same (i : Nat) (small : i < 4) :
        before (new.addr x y + i) = after (new.addr x y + i) := by
      have := readInWindow valid (everyPixelByte active.1 active.2 small)
      exact stable _ (by omega) (by omega)
    have b := same 0 (by decide)
    simp only [Nat.add_zero] at b
    simp only [sample, rgb, b, same 1 (by decide), same 2 (by decide)]
  · simp [sample, active]

end HDLCD
