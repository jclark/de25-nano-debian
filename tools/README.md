# Tests to run on the board

Copy what you need to the board. All of these are for stage 2, with the base core selected.

## The PTP clock's trigger input and pulse output

With a jumper from JP1 pin 6 (pulse output) to pin 14 (trigger input), the clock timestamps
its own pulses. `testptp` is the kernel's own test program,
`tools/testing/selftests/ptp/testptp.c` in the kernel source; compile it for arm64, on the
board with `gcc` or with the cross-compiler, against the headers of this kernel
(`make headers_install`).

```
sudo ./testptp -d /dev/ptp0 -i 1 -p 1000000000     # a pulse every second on output 1
sudo ./testptp -d /dev/ptp0 -i 1 -e 5              # five timestamps from input 1
```

A good result is five events on index 1, one second apart, each a few nanoseconds after the
second (`...000000015`).

## UART0

With a jumper from JP1 pin 8 (TX) to pin 10 (RX):

```
python3 uart-loop.py /dev/ttyS1
```

prints `sent 224 received 224 match True`.

## HDMI

With a monitor connected. `hdmi-test.py` writes test patterns straight into the frame buffer
(`/dev/fb0`); run it as root.

```
sudo python3 hdmi-test.py pattern        # colour bars, ramps and fine lines
sudo python3 hdmi-test.py sweep 5        # step the transmitter's clock delay, 5 s each
sudo python3 hdmi-test.py move 10        # a moving bar: a heavy load on the memory
```

Both tools support `sweep` only on older cores that use `de25-hdmi-init`. With HDLCD
the kernel drives the transmitter. To test a different clock delay, change
`adi,clock-delay` in the overlay template, rebuild the overlay and boot with it.

To put the text console back afterwards: `printf '\033c' | sudo tee /dev/tty1` and
`sudo systemctl restart getty@tty1`.

### Checked by a capture device

`hdmi-capture-test.py` does the looking instead of a person. It runs on another machine, one
with a USB HDMI capture device connected to the board's HDMI output, and reaches the board by
ssh (a user with sudo without a password; `i2c-tools` on the board for `sweep`). It needs
`python3` and `v4l2-ctl` (package `v4l-utils`), and access to the capture device
(`/dev/video0` unless `--device` says otherwise).

```
python3 hdmi-capture-test.py BOARD check        # both test pictures, at the clock delay in use
python3 hdmi-capture-test.py BOARD sweep        # the same at each of the 8 clock delays
python3 hdmi-capture-test.py BOARD soak 600     # a still picture for 600 s, every captured frame compared
```

It keeps the capture stream open throughout the test because closing it disconnects the
MS2109's HDMI input. With HDLCD, `/dev/fb0` can remain present while HDMI is off.
The tool waits up to 20 seconds for the output to come back before saving the
picture in a private directory under `/var/tmp` on the board.
It writes pictures into the frame buffer, captures them, and compares every pixel with what
the capture device should give. One picture toggles one of the 24 data wires at a time, at
random on every pixel; the other is a random grey on every pixel, so all 24 toggle together.
A good result is `0 wrong` for both. `sweep` shows which delays are clean and, at the edge,
which wires fail first; it puts the delay back. All three put the console picture back.

It is written for the MacroSilicon MS2109 (USB ID `534d:2109`), a cheap device that is not
lossless but is exactly repeatable; the comment at the top of the script says what it does
to a picture and how the test allows for it. Its limits: it sees 5 frames a second of the
board's 60, and it tests the whole path, cable and capture device included.

### Bit for bit, on an HDLCD core

`hdmi-exact-test.py` needs a capture device that gives uncompressed 24-bit RGB. It is written
for a MacroSilicon USB 3 device (USB ID `345f:2132`) on a USB 3 port, which passes 1080p60 on
unchanged. It can run on any machine that reaches both the board and the machine with the
capture device by ssh. Both need `python3`; nothing is installed on either.

```
python3 hdmi-exact-test.py BOARD CAPTURE modes            # random pictures in each mode
python3 hdmi-exact-test.py BOARD CAPTURE patterns         # 1080p60: each data wire alone, all together
python3 hdmi-exact-test.py BOARD CAPTURE switch           # 1080p60 again after each other mode
python3 hdmi-exact-test.py BOARD CAPTURE flip 10          # a different picture on every frame
python3 hdmi-exact-test.py BOARD CAPTURE soak 300 --load  # 1080p60 with the board's memory busy
```

It sets the modes and flips buffers through DRM, so it needs the HDLCD driver, and compares
every bit of every captured frame. The console comes back at the end. The capture device
rescales 1080p24, 1080p48 and 720p100, so `modes` leaves those out.

## Fan

```
grep . /sys/class/hwmon/hwmon*/name          # find amc6821
cat /sys/class/hwmon/hwmonN/fan1_input       # rpm
cat /sys/class/hwmon/hwmonN/temp2_input      # the FPGA's temperature, millidegrees
```

The curve's settings are in `/etc/default/de25-fan`.
