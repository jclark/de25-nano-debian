# Install

This page is for installing the released card image on a DE25-Nano. Nothing has to be built,
and no software from Altera is needed.

You need the board with its power supply, a microSD card of 4 GB or more with a card reader,
and an Ethernet connection to a network with DHCP. Keep the microSD card that came with the
board as it is: putting it back is how you return to Terasic's system.

## Write the card

Download the card image, `de25-nano-<version>.img.xz`, from the
[latest release](https://github.com/jclark/de25-nano-debian/releases/latest).

Write it to the card with [balenaEtcher](https://etcher.balena.io/), which runs on Windows,
macOS and Linux: choose the downloaded file (it does not need unpacking), choose the card,
and start. Raspberry Pi Imager does the same job with its "Use custom" choice. On Linux the
command line works too, with the card's device name in place of `sdX`:

```
xzcat de25-nano-v*.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync
```

If you log in with ssh keys, you can give the card your public keys now. Take the card out
and put it back in; it shows up as a small drive called `FIRMWARE`. Copy your public key
file there under the name `authorized_keys`. A file called `hostname`, containing one word,
names the board; without it the name is `de25-nano`.

## Start the board

Put the card in the board, connect Ethernet and plug in the power. The fan is loud at this
stage. After about a minute the board is on the network. Find its address in your router's
list of devices, where it appears under its name, and log in as the user `debian`:

```
ssh debian@<address>
```

With an `authorized_keys` file on the card, your key is accepted and passwords are not.
Without one, the password is `debian`, and you are asked to choose a new one straight away.
`sudo` does not ask for a password.

The board is now running Debian with its network port, and that is all: HDMI, the fan
control and the signals on the 40-pin GPIO headers come with the FPGA's core image, which
is the next step.

## Select the core

The board's flash chip holds Terasic's own FPGA design. This step replaces the contents of
the flash, after saving them to the card, so that the board loads the FPGA's core image from
the card at every boot.

```
sudo de25-fpga select base
sudo reboot
```

The first command explains that the flash has to be written for this core and asks for
confirmation. Nothing is written until the reboot. During the reboot, watch the small LED
beside the two push-buttons marked `HPS RST` and `HPS KEY`, next to the slide switches:

| LED | Meaning |
|---|---|
| One second on, one second off | Working. Leave the power connected. |
| Steady on | Finished. Unplug the power, wait a few seconds, and plug it in again. |
| Blinking fast | It failed. See [flash-jtag.md](flash-jtag.md). |

It takes about two minutes. After the power has been unplugged and plugged in again, the
board starts with the core loaded: the fan goes quiet, a monitor on the HDMI socket shows
the console, and the GPIO header signals listed in [how-it-works.md](how-it-works.md) are
there.

The saved flash contents are on the card's `FIRMWARE` drive as a file named
`saved-` followed by eight characters, ending in `.rpd`. Copy it to another computer as well.

## Updating

A newer release does not need a new card. New versions of this project's packages go into
its APT archive, often without a new card image, and the card is set up to use the archive,
so the board is brought up to date together with Debian's own packages:

```
sudo apt update
sudo apt full-upgrade
sudo reboot
```

`full-upgrade` rather than `upgrade`, because a release sometimes replaces one package by
another, which `upgrade` does not do; it would hold those packages back. A new kernel and a
new version of the selected core take effect at that reboot. The flash is never written by
an update. If a release has a new HPS image that needs the flash written, the installation
says so, and `sudo de25-fpga flash-write` does it when you choose; the release notes say
when that is the case.

Old kernels stay in the boot menu as its later entries. `sudo apt autoremove`, after the
reboot, removes those that came from the archive; it keeps the running one. A kernel
installed by name stays until it is removed by name, once `uname -r` shows the new one:

```
sudo apt remove linux-image-<release>
```

A card written from release 0.2 does not know the archive yet. Download the keyring package
to the board from the link on the archive's page,
[jclark.github.io/de25-nano-debian](https://jclark.github.io/de25-nano-debian/), then:

```
sudo apt install ./de25-nano-archive-keyring_*_all.deb
sudo apt update
sudo apt install linux-image-de25-nano
sudo apt full-upgrade
sudo reboot
```

The kernel that card came with, 7.4-rc3, stays as the second entry of the boot menu until it
is removed as above: `sudo apt remove
linux-image-7.4.0-rc3-de25-nano-20261116-gb4c2f4ca452e`. A card written from release 0.1
has none of these packages: write a new card.

Installing a release's `.deb` files by hand still works too: download those of the
[latest release](https://github.com/jclark/de25-nano-debian/releases/latest), which has all
of them, to the board and run `sudo apt install ./*.deb`. The kernel is then installed by
name, and stays until it is removed by name.

If the board does not start after an update that brought a new U-Boot (the update says
"U-Boot on the SD card has been updated"), the U-Boot it had is still on the card. On
another computer, rename `u-boot-previous.itb` on the card's `FIRMWARE` drive to
`u-boot.itb`, and put the card back.

## Going back

To put the saved flash contents back:

```
sudo de25-fpga flash-restore
sudo systemctl halt
```

Then unplug the power and plug it in again. The board runs this card as it did before the
flash was written. With Terasic's card in place of this one, it is as it came.

`sudo de25-fpga status` shows at any time what the flash holds and which core is selected
and running; `man de25-fpga` describes the command.
