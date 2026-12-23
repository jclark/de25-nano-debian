# U-Boot script for the DE25-Nano, kept as boot.scr on the FAT partition of the SD card.
#
# U-Boot's stock boot command scans the bootable partitions for a boot menu
# (extlinux/extlinux.conf) and for a script. It finds this script first (the FAT partition is
# partition 1 and has no menu), runs it, and goes on to the menu on the root partition.
# U-Boot prints "SCRIPT FAILED: continuing..." when a script returns; that is its normal wording.
# No apostrophes in the commands below, also not inside double quotes: this U-Boot's shell
# answers "syntax error" to the whole script.
#
# Wrap it after any change:
#   mkimage -A arm64 -T script -C none -n "DE25-Nano boot script" -d boot.cmd boot.scr

# The device tree: the boot menu's "fdtdir" line names the kernel package's device tree
# directory, and U-Boot loads this file from it.
setenv fdtfile altera/socfpga_agilex5_de25_nano.dtb

# Overlays named on the boot menu's "fdtoverlays" line are applied only if this variable, the
# address they are loaded to, is set. It is set below, when the core image has loaded.
setenv fdtoverlay_addr_r

# The kernel in a Debian kernel package is compressed. U-Boot unpacks it to this address
# before starting it; the size is the largest compressed kernel it will accept.
setenv kernel_comp_addr_r 0x90000000
setenv kernel_comp_size 0x2000000

# Whether the chip's Secure Device Manager (SDM) keeps the QSPI flash to itself. It does with
# the factory flash contents; with the HPS image built here it hands the flash to the SoC,
# and the SPL records the flash controller's clock rate, which U-Boot puts in
# qspi_clock. No rate means the SDM kept the flash.
setenv flash_sdm no
if test "${qspi_clock}" = "<0x00000000>"; then
    setenv flash_sdm yes
fi

# A flash write asked for with "de25-fpga select" or "de25-fpga flash-write": the file write-on-boot.rpd beside this
# script holds the new flash contents, and write-on-boot.txt their crc32. It is done here,
# through the SDM, on a board whose flash the SDM keeps. The LED wired to the SoC (HPS_LED)
# shows how it is going:
#   one second on, one second off   working: leave the power alone
#   steady on                       written and verified: unplug the power
#   four times a second             failed
# Nothing is erased until the new contents have been checked against their crc32 and the
# contents the flash had before are safe on the card: they are saved beside this script as
# saved-<crc32>.rpd and read back from the card.
# Memory used: 0x90000000 the flash as it was; 0x92000000 the new contents; 0x94000000 what
# is read back from the card or the flash; 0x98000000 the small text files.
if test "${flash_sdm}" = yes && test -e mmc 0:1 write-on-boot.rpd; then
    led hps_led0 blink 2000
    echo "*** Flash write requested (de25-fpga). Do not unplug the power. ***"
    setenv flash_ok yes

    setenv flash_step "loading write-on-boot.rpd and write-on-boot.txt"
    echo "${flash_step}"
    setenv flash_new_crc
    load mmc 0:1 0x98000000 write-on-boot.txt || setenv flash_ok no
    if test "${flash_ok}" = yes; then
        env import -t 0x98000000 ${filesize} flash_new_crc || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        load mmc 0:1 0x92000000 write-on-boot.rpd || setenv flash_ok no
        setenv flash_size ${filesize}
    fi
    if test "${flash_ok}" = yes; then
        setenv flash_step "checking write-on-boot.rpd"
        # Its size: a multiple of 4, more than 0 and no more than the flash, 0x1000000.
        setexpr flash_chk ${flash_size} % 4
        test "${flash_chk}" = 0 || setenv flash_ok no
        setexpr flash_chk ${flash_size} - 1
        setexpr flash_chk ${flash_chk} / 1000000
        test "${flash_chk}" = 0 || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        hash crc32 0x92000000 ${flash_size} flash_chk || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        test "${flash_chk}" = "${flash_new_crc}" || setenv flash_ok no
    fi

    # The request is used up before the flash is touched: whatever happens next, the write
    # is not tried again by itself.
    if fatrm mmc 0:1 write-on-boot.rpd; then
        fatrm mmc 0:1 write-on-boot.txt
    else
        if test "${flash_ok}" = yes; then
            setenv flash_step "removing write-on-boot.rpd"
        fi
        setenv flash_ok no
    fi

    if test "${flash_ok}" = yes; then
        setenv flash_step "reading the present flash contents"
        echo "${flash_step} (about 75 s)"
        sdmflash read 0 0x90000000 0x1000000 || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        hash crc32 0x90000000 0x1000000 flash_crc || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        setenv flash_step "saving the present flash contents as saved-${flash_crc}.rpd"
        echo "${flash_step}"
        setenv filesize
        size mmc 0:1 saved-${flash_crc}.rpd
        if test "${filesize}" = 1000000; then
            echo "saved-${flash_crc}.rpd is already on the card"
        else
            fatwrite mmc 0:1 0x90000000 saved-${flash_crc}.rpd 0x1000000 || setenv flash_ok no
        fi
    fi
    if test "${flash_ok}" = yes; then
        setenv flash_step "checking saved-${flash_crc}.rpd on the card"
        echo "${flash_step}"
        setenv filesize
        load mmc 0:1 0x94000000 saved-${flash_crc}.rpd || setenv flash_ok no
        test "${filesize}" = 1000000 || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        hash crc32 0x94000000 0x1000000 flash_chk || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        test "${flash_chk}" = "${flash_crc}" || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        setenv flash_step "erasing the flash"
        echo "${flash_step} (about 8 s)"
        sdmflash erase 0 0x1000000 || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        setenv flash_step "writing the flash"
        echo "${flash_step}"
        sdmflash write 0 0x92000000 ${flash_size} || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        setenv flash_step "comparing the flash with what was written"
        echo "${flash_step}"
        sdmflash read 0 0x94000000 ${flash_size} || setenv flash_ok no
    fi
    if test "${flash_ok}" = yes; then
        cmp.b 0x92000000 0x94000000 ${flash_size} || setenv flash_ok no
    fi

    if test "${flash_ok}" = yes; then
        led hps_led0 on
        echo "*** The flash is written and verified. ***"
        echo "*** Unplug the power, then plug it in again. ***"
    else
        # A one-line text file for "de25-fpga status": failed_while=<the step>. The export
        # ends with a zero byte, which is left out.
        setenv failed_while "${flash_step}"
        env export -t 0x98000000 failed_while
        setexpr flash_chk ${filesize} - 1
        fatwrite mmc 0:1 0x98000000 write-on-boot-failed.txt ${flash_chk}
        led hps_led0 blink 250
        echo "*** The flash write FAILED while ${flash_step}. ***"
        echo "*** After a power cycle, sudo de25-fpga status says what the card recorded. ***"
    fi
    # Stay here: what the chip runs now and what the flash holds may no longer belong together.
    while true; do
        sleep 1
    done
fi

setenv core_loaded no

# The core image, fpga.rbf, beside this script. "de25-fpga select" puts it there. The chip
# loads a core image only on an HPS image with the same HPS IO hash, and after refusing one
# the board hangs at its next restart until it is power cycled. So the core is loaded only
# when the SDM has handed the flash over (the factory contents carry no such hash), and only
# when the two hashes, read here, are the same (de25-fpga makes the same check): the core
# image has it at +0x374 in its IO section, which follows the CMF section, whose size is at
# 0x408; the flash has it at +0x348 in the HPIO section at 0x200000. If the flash cannot be
# read, the core is loaded as before, unchecked.
# Memory used: kernel_addr_r the core image; 0x98000000 the start of the HPIO section.
if test -e mmc 0:1 fpga.rbf; then
    if test "${flash_sdm}" = yes; then
        echo "fpga.rbf is on the card but the flash is not written yet: booting without a core image"
    elif load mmc 0:1 ${kernel_addr_r} fpga.rbf; then
        setenv core_size ${filesize}
        setenv core_fits unknown
        if sf probe && sf read 0x98000000 0x200000 0x400; then
            setenv core_fits no
            setexpr.l hash_magic *0x98000000
            setexpr.l hash_type *0x9800000c
            if test "${hash_magic}" = 97566593 && test "${hash_type}" = 4f495048; then
                # The IO section of the core image, if it lies inside the file.
                setexpr hash_a ${kernel_addr_r} + 408
                setexpr.l hash_io *${hash_a}
                setexpr hash_chk ${hash_io} + 400
                setexpr hash_chk ${hash_chk} / ${core_size}
                if test "${hash_chk}" = 0; then
                    setexpr hash_a ${kernel_addr_r} + ${hash_io}
                    setexpr.l hash_magic *${hash_a}
                    setexpr hash_b ${hash_a} + c
                    setexpr.l hash_type *${hash_b}
                    if test "${hash_magic}" = 97566593 && test "${hash_type}" = 4f49; then
                        setexpr hash_b ${hash_a} + 374
                        if cmp.b ${hash_b} 0x98000348 20; then
                            setenv core_fits yes
                        fi
                    fi
                fi
            fi
        fi
        if test "${core_fits}" = no; then
            echo "*** fpga.rbf does not carry the HPS IO hash of the HPS image in the flash: booting without a core image ***"
            echo "*** sudo de25-fpga status says which cores load on this flash ***"
        else
            if test "${core_fits}" = unknown; then
                echo "The flash could not be read: fpga.rbf is loaded unchecked"
            fi
            if fpga load 0 ${kernel_addr_r} ${core_size}; then
                bridge enable
                setenv fdtoverlay_addr_r 0x87000000
                setenv core_loaded yes
            else
                echo "*** fpga.rbf was not accepted: booting without a core image ***"
                echo "*** The next restart will hang. Run: sudo de25-fpga disable, then power cycle the board ***"
            fi
        fi
    else
        echo "*** fpga.rbf could not be read from the card: booting without a core image ***"
    fi
else
    echo "No fpga.rbf on the card: booting without a core image"
fi

# EMAC0's PTP clock from the FPGA (how-it-works.md, "EMAC0's PTP clock from the FPGA"). EMAC0
# is the SoC's first Ethernet MAC, the board's Ethernet port. Off by default: EMAC0 then uses
# its own PTP clock and nothing here touches the core. "de25-fpga set emac0-clock" turns it
# on: it puts emac0-clock.txt beside this script, naming what the FPGA makes EMAC0's PTP
# clock from (emac0_clock=board, or a pin: jp1-1, jp1-3, jp2-1, jp2-3), and an overlay in
# /boot/dtbo that tells Linux to take EMAC0's PTP clock from the FPGA, which the boot menu
# applies with the core's overlay. Here the core is asked, once, to make EMAC0's 400 MHz from
# that reference. A pin must pass a check first (10 MHz, and the PLL locks on it).
# If the pin fails, the core makes the clock from the board clock instead.
# If the PLL cannot lock on the board clock either, the core makes no clock.
# Linux still uses the FPGA's clock input, so the PHC runs at the wrong rate.
# This script prints a warning on the console.
# The outcome goes to the console and to emac0-clock-result.txt beside this script (written only
# when it changes), for "de25-fpga status":
#   emac0_clock_result=<state> <source> <pin> <pin result> [<count>]
# state in-use, failed, no-answer, no-core or no-block; source the reference in use (board, a
# pin, none); pin the pin asked for (or none); pin result what became of it (in-use, no-signal,
# no-lock, none); count the pin's edges in 10 ms.
# The core registers, at 0x20010100: +0 ID (30434b32), +4 SEL (1 to 4 jp1-1, jp1-3, jp2-1,
# jp2-3; 5 the board clock), +8 STATUS (bits 2:0 state: 1 checking, 2 in use, 3 failed; bits
# 6:4 the reference in use; bits 9:8 the pin: 1 in use, 2 no signal, 3 no lock), +c COUNT (the
# pin, edges in 10 ms; 10 MHz gives 0x186a0). Reading them is safe also with a core that has
# none: the bridges to them carry no error responses.
# Memory used: 0x98000000 and 0x98100000 small text files.
setenv emac0_clock
if test -e mmc 0:1 emac0-clock.txt; then
    if load mmc 0:1 0x98000000 emac0-clock.txt; then
        env import -t 0x98000000 ${filesize} emac0_clock
    fi
    if test -z "${emac0_clock}"; then
        setenv emac0_clock board
    fi
    setenv emac0_clock_sel 5
    setenv emac0_clock_pin none
    if test "${emac0_clock}" = jp1-1; then
        setenv emac0_clock_sel 1
    fi
    if test "${emac0_clock}" = jp1-3; then
        setenv emac0_clock_sel 2
    fi
    if test "${emac0_clock}" = jp2-1; then
        setenv emac0_clock_sel 3
    fi
    if test "${emac0_clock}" = jp2-3; then
        setenv emac0_clock_sel 4
    fi
    if test "${emac0_clock_sel}" != 5; then
        setenv emac0_clock_pin ${emac0_clock}
    else
        if test "${emac0_clock}" != board; then
            echo "*** EMAC0 PTP clock: emac0-clock.txt names no reference (${emac0_clock}): the board clock ***"
        fi
    fi
    if test "${core_loaded}" != yes; then
        setenv emac0_clock_result "no-core none ${emac0_clock_pin} none"
        echo "EMAC0 PTP clock: no core image loaded: EMAC0 keeps its own PTP clock"
    else
        setexpr.l emac0_clock_id *0x20010100
        if test "${emac0_clock_id}" != 30434b32; then
            setenv emac0_clock_result "no-block none ${emac0_clock_pin} none"
            echo "*** EMAC0 PTP clock: this core cannot make the EMAC0 PTP clock, but Linux is told to take it from the FPGA ***"
            echo "*** Select a core built on de25-nano-core-base 0.6 or later, or run: sudo de25-fpga set emac0-clock internal ***"
        else
            mw.l 0x20010104 ${emac0_clock_sel}
            # At most 20 waits of 10 ms: the core takes about 1 ms for the board clock, 21 ms for
            # a good pin, 11 or 42 for a pin that fails, 62 if nothing locks.
            setenv emac0_clock_n 0
            setenv emac0_clock_state 1
            while test "${emac0_clock_state}" = 1 && test "${emac0_clock_n}" != 14; do
                sleep 0.01
                setexpr emac0_clock_n ${emac0_clock_n} + 1
                setexpr.l emac0_clock_st *0x20010108
                setexpr emac0_clock_state ${emac0_clock_st} % 8
            done
            setexpr emac0_clock_src ${emac0_clock_st} / 10
            setexpr emac0_clock_src ${emac0_clock_src} % 8
            setexpr emac0_clock_pr ${emac0_clock_st} / 100
            setexpr emac0_clock_pr ${emac0_clock_pr} % 4
            setexpr.l emac0_clock_count *0x2001010c
            setenv emac0_clock_source none
            if test "${emac0_clock_src}" = 5; then
                setenv emac0_clock_source board
            fi
            if test "${emac0_clock_src}" != 0 && test "${emac0_clock_src}" != 5; then
                setenv emac0_clock_source ${emac0_clock_pin}
            fi
            setenv emac0_clock_pin_result none
            if test "${emac0_clock_pr}" = 1; then
                setenv emac0_clock_pin_result in-use
            fi
            if test "${emac0_clock_pr}" = 2; then
                setenv emac0_clock_pin_result no-signal
                echo "*** EMAC0 PTP clock: no 10 MHz on ${emac0_clock_pin} (0x${emac0_clock_count} edges in 10 ms, 10 MHz gives 0x186a0) ***"
            fi
            if test "${emac0_clock_pr}" = 3; then
                setenv emac0_clock_pin_result no-lock
                echo "*** EMAC0 PTP clock: the PLL did not lock on ${emac0_clock_pin} ***"
            fi
            setenv emac0_clock_state_name no-answer
            if test "${emac0_clock_state}" = 2; then
                setenv emac0_clock_state_name in-use
                if test "${emac0_clock_source}" = board && test "${emac0_clock_pin}" != none; then
                    echo "*** EMAC0 PTP clock: 400 MHz made from the board clock instead ***"
                else
                    if test "${emac0_clock_source}" = board; then
                        echo "EMAC0 PTP clock: 400 MHz made from the board clock"
                    else
                        echo "EMAC0 PTP clock: 400 MHz made from the 10 MHz on ${emac0_clock_source}"
                    fi
                fi
            fi
            if test "${emac0_clock_state}" = 3; then
                setenv emac0_clock_state_name failed
            fi
            if test "${emac0_clock_state_name}" != in-use; then
                echo "*** EMAC0 PTP clock: the core gave EMAC0 no PTP clock (${emac0_clock_state_name}), but Linux is told to take it from the FPGA ***"
                echo "*** Run: sudo de25-fpga set emac0-clock internal, then reboot ***"
            fi
            setenv emac0_clock_result "${emac0_clock_state_name} ${emac0_clock_source} ${emac0_clock_pin} ${emac0_clock_pin_result} 0x${emac0_clock_count}"
        fi
    fi
    # The result, for de25-fpga status: written only when it differs from what the card has.
    # The export ends with a zero byte, which is left out.
    env export -t 0x98000000 emac0_clock_result
    setexpr emac0_clock_len ${filesize} - 1
    setenv emac0_clock_same no
    if test -e mmc 0:1 emac0-clock-result.txt; then
        if load mmc 0:1 0x98100000 emac0-clock-result.txt; then
            if test "${filesize}" = "${emac0_clock_len}"; then
                if cmp.b 0x98000000 0x98100000 ${emac0_clock_len}; then
                    setenv emac0_clock_same yes
                fi
            fi
        fi
    fi
    if test "${emac0_clock_same}" != yes; then
        fatwrite mmc 0:1 0x98000000 emac0-clock-result.txt ${emac0_clock_len}
    fi
else
    if test -e mmc 0:1 emac0-clock-result.txt; then
        fatrm mmc 0:1 emac0-clock-result.txt
    fi
fi
