# Install

You need the board and its power supply,
a microSD card of 4 GB or more with a card reader
and an Ethernet connection to a network with DHCP.
Nothing has to be built, and no software from Altera is needed.
Keep the microSD card that came with the board aside and unchanged.
Putting it back is how you return to Terasic's system.

## Write the card

Download `de25-nano-<version>.img.xz` from the [latest release](https://github.com/jclark/de25-nano-debian/releases/latest).

Write the image to the card using [balenaEtcher](https://etcher.balena.io/) on Windows, macOS or Linux.
Select the downloaded `.img.xz` file without unpacking it, select the card and start.
Raspberry Pi Imager works in the same way using its "Use custom" option.
On Linux you can also write the card from the command line, replacing `sdX` with the card's device name:

```
xzcat de25-nano-v*.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync
```

If you log in with ssh keys, you can copy your public keys to the card now.
Unplug and reinsert the card so it mounts as a small drive named `FIRMWARE`.
Copy your public key file there under the name `authorized_keys`.
You can also create a single-word file named `hostname` to set the board's hostname.
Without it, the hostname is `de25-nano`.

## Start the board

Insert the card into the board, connect Ethernet and plug in power.
The fan runs loud at this stage.
After about a minute the board appears on your network.
Find its IP address in your router's device list under its hostname and log in as `debian`:

```
ssh debian@<address>
```

If you added an `authorized_keys` file, ssh accepts your key and disables password login.
Otherwise the initial password is `debian`, and you are prompted to change it straight away.
`sudo` does not ask for a password.

The board is now running Debian with Ethernet working, and nothing that depends on the FPGA yet.
HDMI output, fan control and the signals on the 40-pin GPIO headers come from the FPGA core image,
which is set up in the next step.

## Select the core

From the factory, the board's flash holds Terasic's FPGA design.
Selecting the base core backs up the factory flash contents to the card and replaces them with the HPS image.
The board then loads the FPGA core image from the card on every boot.

```
sudo de25-fpga select base
sudo reboot
```

The first command explains that the flash needs to be written for this core and asks for confirmation.
Nothing is written until you reboot.
During the reboot, watch the small LED next to the `HPS RST` and `HPS KEY` push-buttons, beside the slide switches:

| LED | Meaning |
|---|---|
| One second on, one second off | Working. Leave power connected. |
| Steady on | Finished. Unplug power, wait a few seconds and plug it back in. |
| Blinking fast | Failed. See [flash-jtag.md](flash-jtag.md). |

The whole process takes about two minutes.
After power cycling the board, it boots with the base core loaded.
The fan goes quiet, a monitor on the HDMI port shows the console
and the GPIO header signals listed in [how-it-works.md](how-it-works.md) become available.

The saved factory flash contents are on the card's `FIRMWARE` drive
as `saved-` followed by eight hex characters and `.rpd`.
Copy this file to another computer as well.

## Updating

You do not need a new card for newer releases.
Updated packages are published to the project's APT archive, often without a new card image.
The card is already configured to use the archive,
so the board updates alongside standard Debian packages:

```
sudo apt update
sudo apt full-upgrade
sudo reboot
```

Use `full-upgrade` rather than `upgrade` because a release occasionally replaces one package with another,
which `upgrade` would hold back.
A new kernel or updated core image takes effect after the reboot.
The flash is never written by an update.
If a release includes a new HPS image that requires a flash update,
`apt` says so during installation and the release notes mention it.
Run `sudo de25-fpga flash-write` when you choose.

Old kernels stay in the boot menu as later entries.
Running `sudo apt autoremove` after rebooting removes old kernels that came from the archive
while keeping the running one.
A kernel package installed manually by name stays until you remove it explicitly,
once `uname -r` confirms you are running the new kernel:

```
sudo apt remove linux-image-<release>
```

A card written from release 0.2 does not have the APT archive configured yet.
Download the keyring package from [jclark.github.io/de25-nano-debian](https://jclark.github.io/de25-nano-debian/)
onto the board and run:

```
sudo apt install ./de25-nano-archive-keyring_*_all.deb
sudo apt update
sudo apt install linux-image-de25-nano
sudo apt full-upgrade
sudo reboot
```

The 7.4-rc3 kernel from that card stays as the second boot menu entry until you remove it with
`sudo apt remove linux-image-7.4.0-rc3-de25-nano-20261116-gb4c2f4ca452e`.
A card from release 0.1 predates these packages.
Write a new card instead.

You can also install a release's `.deb` files manually.
Download all of them from the [latest release](https://github.com/jclark/de25-nano-debian/releases/latest) onto the board
and run `sudo apt install ./*.deb`.
When installed this way, the kernel is installed by name and stays until you remove it by name.

If the board does not start after a U-Boot update, the previous U-Boot is still on the card.
Such an update prints "U-Boot on the SD card has been updated".
On another computer, rename `u-boot-previous.itb` to `u-boot.itb` on the card's `FIRMWARE` drive
and put the card back.

## Going back

To put the saved factory flash contents back:

```
sudo de25-fpga flash-restore
sudo systemctl halt
```

Then unplug power and plug it back in.
The board runs this card just as it did before the flash was written.
With Terasic's original card in place of this one, the board is back to its factory state.

Run `sudo de25-fpga status` at any time to see what is in flash and which core is selected and running.
See `man de25-fpga` for full documentation of the command.
