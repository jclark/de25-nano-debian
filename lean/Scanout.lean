import Std

/-! The HPS window and the Avalon reader describe the same bytes.
    Addresses and sizes are parameters, as in the overlay's range check. -/
namespace Scanout

def window : Nat := 2 ^ 30
def wordBytes : Nat := 32

/-- The low 30 bits of the HPS address select a byte in LPDDR4B.
    Dropping the low five bits selects its Avalon word. -/
def firstWord (base : Nat) := base % window / wordBytes

/-- Every byte of an aligned frame maps back to its original HPS address. -/
theorem roundTrip (base size i : Nat) (lo : window ≤ base)
    (hi : base + size ≤ 2 * window) (aligned : base % wordBytes = 0)
    (inside : i < size) :
    window + (firstWord base + i / wordBytes) * wordBytes + i % wordBytes = base + i := by
  unfold firstWord
  unfold window wordBytes at *
  omega

/-- Even the last beat of the last complete burst fits the 25-bit word offset.
    The reader can advance to the one-past address but must never issue it. -/
theorem burstFits (base words issued count : Nat) (lo : window ≤ base)
    (hi : base + words * wordBytes ≤ 2 * window)
    (whole : issued + count ≤ words) (nonempty : 0 < count) :
    firstWord base + issued < 2 ^ 25 ∧
    firstWord base + issued + count ≤ 2 ^ 25 := by
  unfold firstWord
  unfold window wordBytes at *
  omega

/-- Bit slice in hdmi_scanout.sv, including the two leading zeros on Avalon. -/
theorem slice (addr : BitVec 32) :
    ((addr.extractLsb' 5 25).zeroExtend 27).toNat = firstWord addr.toNat := by
  simp [firstWord, window, wordBytes, Nat.shiftRight_eq_div_pow]
  omega

end Scanout
