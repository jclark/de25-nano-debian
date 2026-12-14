import Interface

/-! Interpret observations from the Linux callbacks and the public pins.
    Keep the test inputs separate from the general interface contract. -/
open HDLCD HDLCD.Action

def memory (a : Nat) : UInt8 :=
  (a ^^^ (a >>> 7) ^^^ (a >>> 15) ^^^ (a >>> 23)).toUInt8

def checkTrace (m : Mode) (log : String) : IO Unit := do
  let w := m.h.visible
  let h := m.v.visible
  let a := crop 0x1000 20 (4*w+16) 2 1
  let b := crop 0x120000 12 (4*w+28) 2 1
  let frame := m.h.total * m.v.total
  let blank := m.h.total * h
  let first := frameReads m a
  let next := frameReads m b
  -- Second blank starts another scanout of the same buffer before disable.
  let dma := (first ++ next ++ next).toArray
  let mut debug := 0
  let mut actions := #[]
  let mut vblanks := 0
  let mut pixels := 0
  let mut reads := 0
  let mut beats := 0
  let mut armed := false
  let mut irq := false
  let mut flipped := false
  let mut displayed := a
  for line in log.splitOn "\n" do
    if line.isEmpty then continue
    let kind :: args := line.splitOn " " | throw (IO.userError "missing record")
    let some fields := args.mapM String.toNat? | throw (IO.userError line)
    match kind, fields with
    | "G", [g] =>
      unless g == 0 || g == 11 do throw (IO.userError "debug interrupt mask")
      debug := g
    | "W", [reg, value] =>
      if reg == 0x100 && value == b.base then
        unless pixels > 0 && pixels < blank do throw (IO.userError "late flip")
        flipped := true
      actions := actions.push (write reg value)
    | "R", [reg, value] =>
      if reg == 0 then
        unless product value do throw (IO.userError "probe rejected")
        -- Linux accepts any revision of this product.
        actions := actions.push (read 0 0x1cdc0000)
      else
        if reg == 0x1c then
          unless irq do throw (IO.userError "unsolicited status read")
          irq := false
          if value == 1 && beats != first.length + vblanks*next.length then
            throw (IO.userError "premature DMA_END")
        actions := actions.push (read reg value)
    | "C", [hz] => actions := actions.push (clock hz)
    | "A", [0] =>
      armed := true
      actions := actions.push arm
    | "I", [t] =>
      unless !irq && t == pixels do throw (IO.userError "IRQ without service")
      irq := true
    | "V", [0] =>
      if armed && !flipped then
        throw (IO.userError s!"vblank reported before FB_BASE at pixel clock {pixels}")
      unless flipped && vblanks*frame + blank ≤ pixels && pixels < (vblanks+1)*frame do
        throw (IO.userError s!"missing or stale vblank at pixel clock {pixels}")
      unless reads == beats do throw (IO.userError "retiring a buffer with reads outstanding")
      displayed := atVblank a actions.toList
      unless displayed.base == b.base && displayed.pitch == b.pitch do
        throw (IO.userError "incomplete plane at vblank")
      actions := actions.push vblank
      vblanks := vblanks + 1
    | "B", [] =>
      unless beats < reads do throw (IO.userError "unexpected memory response")
      beats := beats + 1
    | "D", [addr, n, size, kind] =>
      unless legalBurst addr n size kind do throw (IO.userError s!"illegal burst {line}")
      for i in [:n] do
        unless dma[reads]? == some (addr+32*i) do
          throw (IO.userError s!"DMA beat {reads} got {addr+32*i}, expected {dma[reads]?}")
        let phase := if reads < first.length then 0 else if reads < first.length+next.length then 1 else 2
        unless phase == vblanks do throw (IO.userError "DMA outside its frame")
        reads := reads + 1
    | "P", [de, hs, vs, colour] =>
      let x := pixels % m.h.total
      let y := pixels % frame / m.h.total
      let want := sample m displayed memory x y
      unless [de, hs, vs, colour] == [want.active.toNat, want.hs.toNat, want.vs.toNat, want.colour] do
        throw (IO.userError s!"pixel {x},{y} at {pixels} got {line}, expected {repr want}")
      pixels := pixels + 1
    | _, _ => throw (IO.userError s!"unknown record {line}")
  unless pixels == 2*frame && reads == dma.size && beats == reads && vblanks == 2 && !irq do
    throw (IO.userError s!"incomplete trace {pixels} clocks, {reads} beats, {vblanks} vblanks")
  let install := if debug == 0 then [] else [write 0x18 debug]
  let done := if debug == 0 then [] else service 1
  let expected := [read 0 0x1cdc0000, write 0x18 0, write 0x14 0xffffffff] ++ install ++
    [read 0x230 0] ++ a.program h ++ m.program ++ done ++
    [read 0x18 debug, write 0x18 (debug+4), arm] ++ b.program h ++
    service 4 ++ done ++ service 4 ++ done ++
    [read 0x18 (debug+4), write 0x18 debug, write 0x230 0, write 0x18 0]
  for i in [:max actions.size expected.length] do
    unless actions[i]? == expected[i]? do
      throw (IO.userError s!"action {i} got {repr actions[i]?}, expected {repr expected[i]?}")
  IO.println s!"Linux HDLCD {w}x{h} {m.h.positive}/{m.v.positive}: {actions.size} driver actions, {pixels} clocks, {reads} beats passed"

def main (args : List String) : IO Unit := do
  let some [w, h, flags] := args.mapM String.toNat? | throw (IO.userError "width height flags")
  let m := Mode.mk ⟨w,9,7,16,flags.testBit 1⟩ ⟨h,2,3,4,flags.testBit 0⟩ 148500000
  checkTrace m (← (← IO.getStdin).readToEnd)
