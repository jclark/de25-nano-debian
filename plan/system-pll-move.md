# Planned: the system PLL on CLOCK0_50, freeing JP1's PLL

Not done. A change to consider for a later release; nothing depends on it now.

## What to change

Make the 100 MHz system clock (`sys_pll`) with a PLL in HSIO bank 2A, fed from the board's
`CLOCK0_50` (pin `DJ35`, `CLK_T_2A_1p`, a dedicated clock input of bank 2A), instead of the PLL
at `IOPLL_X106_Y53`, fed from `CLOCK1_50` (pin `V16`, bank 6C's `PLLREFCLK2`).

## Why

- Each HVIO block has one PLL, and a pin can feed a PLL directly only within its own block.
- `V16` is in the same block as JP1's pins (banks 6C/6D, PLL `IOPLL_X106_Y53`). By taking its
  system clock from `V16`, the base uses up the only PLL that JP1 pin 1 can feed directly
  (pin 1 is bank 6C's `PLLREFCLK1`; test compiles found that pin 3 reaches no PLL).
- So today a 10 MHz on JP1 pin 1 (a timing board's SMA input, where an external reference such
  as a rubidium or GNSS-disciplined oscillator goes) reaches a PLL only through a clock mux in
  the fabric. That works at the die's edge PLL sites (see "PLL sites" below), but adds routing
  jitter to what is the best reference.
- With the system PLL moved, `IOPLL_X106_Y53` is free, and a setting that names JP1 pin 1 (such
  as `emac0-clock jp1-1`) could use that PLL on the pin's dedicated path: the reference reaches
  the PLL directly, without the fabric, and is running from the start of configuration, as
  Altera's calibration wants (Clocking and PLL User Guide 813671, 2.2.13).
- The reference is chosen by a setting at boot, to match what is connected; nothing needs to
  switch automatically.

## What it takes

1. A test compile: a PLL in bank 2A fed from `DJ35` on its dedicated path, giving 100 MHz,
   with timing met. (A derived design may also use `CLOCK0_50` in the fabric, as the timing
   design's clock controller does: a clock pin feeds one PLL directly and the fabric as well.)
   Check that nothing else wants bank 2A's PLLs.
   - The pin becomes the base's: today `DJ35` is the timing design's own port (`ts_clk50`).
     With the system PLL on it, the base has the port, and a derived design reads it as one of
     the top level's ports instead of declaring its own: a change to the derived-design
     interface (fpga/README.md, "Building on this design"), to be made with the timing design.
   - The SoC settings must not change: the HPS IO hash of the compile has to be the HPS image
     0.3's (df9589f2...), or every board would need its flash written. A reference pin of a PLL
     in the fabric should not touch them, but the compile is what shows it.
2. The new system clock checked on a board (its rate, as for the 100 MHz fix in af89252).
3. Then the EMAC0 clock design using the freed PLL for JP1 pin 1: one PLL with one fixed
   reference on its dedicated path, alongside the fabric-fed PLL for the other references.
   JP2's pins have the same choice already: their block's PLL (`IOPLL_X106_Y2`) is free today.

## PLL sites (background)

A PLL fed from the fabric works only in an HVIO block on the die's left or right edge
(`IOPLL_X1_Y3`, `IOPLL_X121_Y6`, `IOPLL_X121_Y31`): there the fabric's signal enters the
periphery beside the PLL. For a PLL in a middle block (`IOPLL_X106_Y2`, `IOPLL_X106_Y53`),
Quartus 26.3 routes the reference along another block's I/O wiring, gives no warning, and the
PLL never locks. A middle block's PLL should be fed from a dedicated clock pin of its own block.
So the base pins its PLLs to tested sites (EMAC0's clock PLL at `IOPLL_X121_Y31`).
