**FartOS**
FartOS is a minimal, terminal-only Linux distribution image for the Raspberry Pi 3 Model B+. It is built on Debian Bookworm (arm64) and is designed around a lightweight command-line environment rather than a graphical desktop.
The repository includes `build-fartos.sh`, a Bash build script that creates a bootable disk image named `fartos.img`.
> **Status:** This is a personal/experimental project. The build script prepares the image, but each image should be tested on the intended Raspberry Pi and storage device before relying on it.
Features
Minimal Debian Bookworm base system for 64-bit ARM.
Raspberry Pi firmware and Linux kernel packages.
Terminal-first login with a custom FartOS prompt.
Animated ASCII cube and FartOS banner in interactive terminals.
Ethernet DHCP and Wi-Fi support through `wpa_supplicant` and `systemd-networkd`.
SSH server enabled for remote administration.
`tmux`, `nano`, `htop`, and other basic command-line utilities.
`fartos` helper command for common system tasks.
Optional installer for a collection of network/security utilities.
First-boot service that attempts to expand the root partition to use the available storage and generates SSH host keys.
Target hardware
Target: Raspberry Pi 3 Model B+
Architecture: 64-bit ARM (`arm64`)
Storage: microSD card or USB mass-storage device
Image size by default: 2048 MB (2 GB)
A storage device of at least 4 GB is recommended. Flashing an image erases the selected device.
Build requirements
Build FartOS from a Debian- or Ubuntu-based Linux system. This can be a physical Linux computer or a Linux virtual machine running in VirtualBox.
You will need:
Debian or Ubuntu, 64-bit (`x86_64` or `arm64`).
Internet access.
Administrator access through `sudo`.
Enough free disk space for the image, downloaded packages, and temporary build files. At least 8 GB free is a sensible starting point.
The ability to use loop devices and mount filesystems. A virtual machine may need sufficient disk space and normal access to its kernel's `binfmt_misc` support.
Windows note: The builder is a Linux Bash script. Do not run it directly in ordinary Windows PowerShell or Command Prompt. On a Windows PC, first install an Ubuntu or Debian virtual machine in VirtualBox, give it internet access and enough free disk space, and run the build inside that VM.
Build the image
Clone or download this repository into your Linux build environment.
Open a terminal and change into the repository directory.
Make the builder executable and run it:
```bash
   chmod +x build-fartos.sh
   sudo ./build-fartos.sh
   ```
The script installs the required build packages with `apt`, creates the disk image and its partitions, bootstraps Debian, installs the kernel/firmware and utilities, applies the FartOS configuration, and then unmounts the image.
When the build completes, the image is written to the current working directory:
```text
fartos.img
```
The first build can take a while because Debian packages must be downloaded and installed.
Windows line-ending fix
If you downloaded or edited the script on Windows and Bash reports an error mentioning `$'\r'` or an unexpected token, convert the script to Linux line endings and run it again:
```bash
sed -i 's/\r$//' build-fartos.sh
sudo ./build-fartos.sh
```
Build options
The builder accepts these environment variables:
Variable	Default	Purpose
`IMG`	`fartos.img`	Output image filename/path.
`SIZE_MB`	`2048`	Image size in megabytes.
`SUITE`	`bookworm`	Debian release used by `debootstrap`.
`MIRROR`	`http://deb.debian.org/debian`	Debian package mirror.
`FARTOS_USER`	`fartos`	First-boot account name.
`FARTOS_PASS`	`fartos`	Initial account password.
`FORCE_PW_CHANGE`	`1`	Set to `1` to require a password change at first login; set to `0` to disable that requirement.
`COMPRESS`	`0`	Set to `1` to also create `fartos.img.xz` after the image is built. The uncompressed `.img` is kept.
Example: build a 4 GB image with a different output name and create a compressed copy:
```bash
export IMG=fartos-custom.img
export SIZE_MB=4096
export COMPRESS=1
sudo -E ./build-fartos.sh
```
To choose a different initial password without putting it directly in the command history, you can enter it interactively before starting the build:
```bash
read -rsp "Choose the initial FartOS password: " FARTOS_PASS
echo
export FARTOS_PASS
sudo -E ./build-fartos.sh
unset FARTOS_PASS
```
The builder uses `sudo -E` when it needs to elevate privileges so that exported build options can be passed through. Your system's `sudo` policy must permit preserving the environment for this to work. You can instead edit the default values near the top of `build-fartos.sh` before building.
> **Important:** The script removes the file named by `IMG` before creating a new image. Do not set `IMG` to a file you need to keep. Back up any existing image first.
Flash FartOS to a storage device
After `fartos.img` has been created:
Safely copy the image to the computer where you will flash it, if necessary.
Open Raspberry Pi Imager or balenaEtcher.
Choose the option to use a custom image and select `fartos.img`.
Select the intended microSD card or USB drive. Double-check the device name/capacity.
Start the write process and allow it to finish. This erases the selected storage device.
Safely eject the device and connect it to the Raspberry Pi 3 B+.
A microSD card is a straightforward first test. The Raspberry Pi 3 B+ can also boot from compatible USB mass-storage devices.
First boot
Connect a display and keyboard to the Pi. Ethernet is the easiest way to get online for the first boot because it is configured for DHCP automatically.
The default login is:
Setting	Default
Username	`fartos`
Initial password	`fartos`
With the default setting `FORCE_PW_CHANGE=1`, the system asks you to change the password at first login. The root account is locked by the build script; use `sudo` for administrator tasks.
On its first boot, FartOS also attempts to expand the root partition to fill the storage device and generates SSH host keys.
Connect to Wi-Fi
At the FartOS prompt, run:
```bash
fartos wifi "Your Wi-Fi name" "Your Wi-Fi password"
```
Then check the network interfaces and assigned addresses:
```bash
fartos ip
```
Ethernet should obtain an address automatically when connected to a network with DHCP.
FartOS commands
The `fartos` command provides shortcuts for common tasks:
Command	Description
`fartos help`	Show the helper-command reference.
`fartos install <package...>`	Update package lists and install packages.
`fartos remove <package...>`	Remove packages and their configuration, then remove unused dependencies.
`fartos search <term>`	Search the package cache.
`fartos update`	Update package lists, upgrade installed packages, and remove unused dependencies.
`fartos wifi <SSID> [password]`	Configure Wi-Fi for `wlan0`.
`fartos ip`	Show network interface addresses.
`fartos info`	Show device, kernel, memory, disk, and network information.
`fartos hud on`	Turn on the terminal cube/banner HUD.
`fartos hud off`	Turn off the terminal cube/banner HUD.
`fartos toot`	Print a random FartOS message.
`t`	Start or reattach to the `tmux` session named `main`.
tmux shortcuts
Inside tmux, use the default prefix `Ctrl+B`, followed by:
`|` to split the window into side-by-side panes.
`-` to split the window into top-and-bottom panes.
`r` to reload `/etc/tmux.conf`.
Optional security-tool installer
FartOS includes an optional installer for a collection of network and security utilities. Run it as root:
```bash
sudo larpstarterpack
```
The installer attempts to install Nmap, Netcat, Gobuster, Nikto, SQLmap, tcpdump, John the Ripper, Hydra, Metasploit, and Aircrack-ng. It prints a success/failure summary at the end. Package availability can vary by architecture and repository, so some tools may fail to install on a particular build.
Use these tools only on devices, networks, and systems you own or have explicit permission to test.
Troubleshooting
`arm64 emulation (binfmt) is not active`
The builder needs ARM64 emulation when building on an x86-64 Linux host. Try restarting the binfmt service, then rerun the builder:
```bash
sudo systemctl restart systemd-binfmt
sudo ./build-fartos.sh
```
If the problem continues, confirm that the QEMU user-mode emulation packages installed successfully and that your Linux VM supports `binfmt_misc`.
`Permission denied`
Run the builder with `sudo`:
```bash
sudo ./build-fartos.sh
```
`No space left on device`
Free space in the Linux build environment or increase the virtual disk size. The build process needs room for the output image and the temporary Debian installation.
Package download or `apt` errors
Check the build machine's internet connection, then try again. Debian mirror or package availability can change over time.
The Pi does not boot
Confirm that the image was written successfully, that the selected storage device is compatible and not smaller than the image, and that the Pi has a reliable power supply. Rebuild the image if the build reported an error. The project targets the Raspberry Pi 3 Model B+; it is not a general-purpose image for every Raspberry Pi model or PC.
Technical overview
The build script performs these main steps:
Installs build dependencies on the Linux build machine.
Creates a raw disk image and an MSDOS partition table.
Creates a FAT32 boot partition and an ext4 root partition.
Uses `debootstrap` to install a minimal Debian Bookworm ARM64 base system.
Installs the Linux kernel, Raspberry Pi firmware, networking tools, SSH, and terminal utilities.
Writes FartOS configuration, helper scripts, the terminal HUD, and first-boot setup.
Unmounts the filesystems and leaves the completed `.img` file in the working directory.
The default image contains two partitions:
`FARTOSBOOT`: FAT32 boot partition, beginning at 4 MiB and ending at 260 MiB.
`FARTOSROOT`: ext4 root filesystem occupying the remainder of the image.
Configuration note for maintainers
The generated `/etc/os-release` currently contains the placeholder project URL `https://example.invalid/fartos`. Replace the `HOME_URL` value in `build-fartos.sh` with the project's real homepage before publishing a release, if one is available.
