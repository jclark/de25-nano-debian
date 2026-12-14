import Std

/-! The HPS window and the Avalon reader describe the same bytes.
    Addresses and sizes are parameters, as in the overlay's range check. -/
namespace Scanout

def window : Nat := 2 ^ 30
def wordBytes : Nat := 32

/-- The low 30 bits of the HPS address select a byte in LPDDR4B.
    Dropping the low five bits selects its Avalon word. -/
def firstWord (base : Nat) := base % window / wordBytes

/-- The reader forms a FIFO word from two consecutive Avalon beats.
    The byte lane can wrap even in the middle of a pixel. -/
theorem roundTrip (base size i : Nat) (lo : window ≤ base)
    (hi : base + size ≤ 2 * window) (inside : i < size) :
    window + (firstWord base + i / wordBytes) * wordBytes +
        base % wordBytes + i % wordBytes = base + i := by
  unfold firstWord
  unfold window wordBytes at *
  omega

/-- Number of beats intersecting a row. -/
def beats (base bytes : Nat) :=
  (base % wordBytes + bytes + wordBytes - 1) / wordBytes

/-- A checked exclusive frame end bounds every visible byte of every row,
    including a last row with no storage for trailing padding. -/
theorem rowFits (base pitch last y bytes limit : Nat)
    (ok : base + last * pitch + bytes ≤ limit) (row : y ≤ last) :
    base + y * pitch + bytes ≤ limit := by
  have := Nat.mul_le_mul_right pitch row
  omega

/-- Exactly the words intersecting the row, with no extra beat for a
    partial final word that already fits in the last response. -/
theorem intersects (base bytes k : Nat) (pos : 0 < bytes) :
    k < beats base bytes ↔
    (base / wordBytes + k) * wordBytes < base + bytes ∧
    base < (base / wordBytes + k + 1) * wordBytes := by
  unfold beats wordBytes
  omega

/-- An unaligned row consumes at most one more beat than FIFO words. -/
theorem extraBeat (base bytes : Nat) :
    beats 0 bytes ≤ beats base bytes ∧ beats base bytes ≤ beats 0 bytes + 1 := by
  unfold beats wordBytes
  omega

/-- The aligned DMA pool contains even the unused lanes of both edge
    beats. The reader may advance to the limit but must never issue it. -/
theorem burstFits (pool pages base bytes issued count : Nat)
    (lo : window ≤ pool) (aligned : pool % wordBytes = 0)
    (hi : pool + pages * 4096 ≤ 2 * window)
    (start : pool ≤ base) (stop : base + bytes ≤ pool + pages * 4096)
    (whole : issued + count ≤ beats base bytes) (nonempty : 0 < count) :
    pool ≤ window + (firstWord base + issued) * wordBytes ∧
    window + (firstWord base + issued + count) * wordBytes ≤ pool + pages * 4096 ∧
    firstWord base + issued < 2 ^ 25 := by
  unfold firstWord beats at *
  unfold window wordBytes at *
  omega

/-- The reader issues full DMA word addresses. Masking off the top
    two bits in the DE25 adapter selects the same Avalon word as before. -/
theorem translate (addr : BitVec 32) :
    (addr.extractLsb' 5 27 &&& 0x1ffffff) = (addr.extractLsb' 5 25).zeroExtend 27 := by
  bv_decide

/-- Bit slice in hdmi_scanout.sv, including the two leading zeros on Avalon. -/
theorem slice (addr : BitVec 32) :
    ((addr.extractLsb' 5 25).zeroExtend 27).toNat = firstWord addr.toNat := by
  simp [firstWord, window, wordBytes, Nat.shiftRight_eq_div_pow]
  omega

end Scanout
