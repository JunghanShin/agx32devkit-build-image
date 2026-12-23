#!/bin/bash
# Build a Jetson AGX Orin Developer Kit image, used to prototype before moving to
# the Seeed A603 + Orin NX (a603-build-image).
# JetPack 6.2 (L4T 36.4.3), the same version and the same package list as the A603 image,
# so software checked here runs on the same libraries there.
# The image gets the JetPack 6.2 runtime and development packages (versions from
# jetpack-6.2.list; see jetson-install-dev.sh), a default user, English locale and keyboard,
# and CAN (can0) up at boot, so the board is usable right after flashing.
#
# This script only generates images. It never writes the board, and by default it
# does not need the board connected: the board identity is passed as environment
# variables below. Writing is done separately by agx32devkit-flash-image.sh with the same
# work directory.
#
# Usage:
#   agx32devkit-build-image.sh [--module 32|64] [--storage nvme|emmc] [-w DIR] [--force] [--with-board]
#     --module      memory size of the developer kit in GB: 32 (P3701-0000, default) or 64 (P3701-0005).
#                   One image cannot serve both. Not used with --with-board.
#     --storage     nvme  root file system on the M.2 NVMe SSD like the A603 (default);
#                         the module's eMMC is left untouched
#                   emmc  root file system on the module's 64GB eMMC, no SSD needed
#     -w DIR        work directory for downloads, Linux_for_Tegra and images
#                   (default: WORK_DIR, else the current directory)
#     --force       delete existing images and generate again
#     --with-board  generate while reading the board in REC at 480 Mbps
#                   (use once to check the board identity values)
# The full log is saved to build-image.log in the work directory.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET="jetson-agx-orin-devkit"
BSP_URL="https://developer.nvidia.com/downloads/embedded/l4t/r36_release_v4.3/release/Jetson_Linux_r36.4.3_aarch64.tbz2"
ROOTFS_URL="https://developer.nvidia.com/downloads/embedded/l4t/r36_release_v4.3/release/Tegra_Linux_Sample-Root-Filesystem_r36.4.3_aarch64.tbz2"
BSP_TBZ="Jetson_Linux_r36.4.3_aarch64.tbz2"
ROOTFS_TBZ="Tegra_Linux_Sample-Root-Filesystem_r36.4.3_aarch64.tbz2"

# JetPack runtime. The NVIDIA r36.4 repository also has 6.2.1 (L4T 36.4.4, 36.4.7), so every
# version is pinned. The list is the same file as in a603-build-image and a603-dev-env.
JETPACK_VERSION="6.2+b77"
PIN_LIST="${SCRIPT_DIR}/jetpack-6.2.list"
PIN_FILE_NAME="jetpack-6.2.pref"
DEV_SCRIPT="${SCRIPT_DIR}/jetson-install-dev.sh"

# Default user and system settings written into the image.
JETSON_USER="${JETSON_USER:-dev}"
JETSON_PASSWORD="${JETSON_PASSWORD:-roqkf}"
JETSON_HOSTNAME="${JETSON_HOSTNAME:-jetson-agx}"
JETSON_TIMEZONE="${JETSON_TIMEZONE:-Asia/Seoul}"

# CAN (can0) brought up at boot by can-setup.service. Change it later on the board in
# /etc/default/can-setup.
CAN_BITRATE="${CAN_BITRATE:-1000000}"

# Board identity for generating without the board. --module picks BOARDSKU, BOARDREV and
# RAMCODE_ID; every value can be overridden with an environment variable. The defaults are
# values read from real developer kits (NVIDIA forum, topic 278977):
#   64GB  Board ID(3701) version(500) sku(0005) revision(R.0)  Chip SKU D0, ramcode 3
#   32GB  Board ID(3701) version(500) sku(0000) revision(M.0)  Chip SKU D0, ramcode 0
# NVIDIA says there that BOARDSKU and FAB matter and BOARDREV does not.
# On a running board, TNSPEC in /etc/nv_boot_control.conf shows BOARDID-FAB-BOARDSKU-BOARDREV.
# RAMCODE_ID is not visible there; run once with --with-board to read it.
BOARDID="${BOARDID:-3701}"
FAB="${FAB:-500}"
CHIP_SKU="${CHIP_SKU:-00:00:00:D0}"
FUSELEVEL="${FUSELEVEL:-fuselevel_production}"

module="32"
storage="nvme"
WORK_DIR="${WORK_DIR:-$(pwd)}"
force=0
with_board=0
args=("$@")
while [[ $# -gt 0 ]]; do
	case "$1" in
		--module) module="${2:?--module needs 64 or 32}"; shift ;;
		--storage) storage="${2:?--storage needs nvme or emmc}"; shift ;;
		-w) WORK_DIR="${2:?-w needs a directory}"; shift ;;
		--force) force=1 ;;
		--with-board) with_board=1 ;;
		-h|--help) sed -n '2,/^$/p' "$0"; exit 0 ;;
		*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done

case "$module" in
	64) sku=0005; rev=R.0; ram=00:00:00:03 ;;
	32) sku=0000; rev=M.0; ram=00:00:00:00 ;;
	*) echo "--module must be 64 or 32: ${module}" >&2; exit 2 ;;
esac
BOARDSKU="${BOARDSKU:-$sku}"
BOARDREV="${BOARDREV:-$rev}"
RAMCODE_ID="${RAMCODE_ID:-$ram}"
if [[ "$with_board" -eq 1 ]]; then
	module="read from the board"
fi

mkdir -p "$WORK_DIR"
WORK_DIR="$(cd "$WORK_DIR" && pwd)"
IMAGE_DIR="${WORK_DIR}/Linux_for_Tegra/tools/kernel_flash/images"
LOG="${WORK_DIR}/build-image.log"
# What the images were made for. agx32devkit-flash-image.sh reads it, so both steps always match.
INFO="${WORK_DIR}/agx-image.info"

# The l4t_initrd_flash.sh arguments must stay the same as in agx32devkit-flash-image.sh.
case "$storage" in
	nvme)
		# Bootloader in QSPI, root file system on the SSD. The QSPI-only layout keeps the
		# tool from writing the eMMC. "external" makes the kernel use the SSD's PARTUUID.
		IMAGE="${IMAGE_DIR}/external/system.img"
		BOOT_ORDER="BootOrderNvme.dtbo"
		FLASH_ARGS=(
			--external-device nvme0n1p1
			-c tools/kernel_flash/flash_l4t_t234_nvme.xml
			-p "-c bootloader/generic/cfg/flash_t234_qspi.xml"
			--showlogs
			--network usb0
			"$TARGET"
			external
		)
		;;
	emmc)
		# Bootloader in QSPI, root file system on the eMMC: the layout of the board file.
		IMAGE="${IMAGE_DIR}/internal/system.img"
		BOOT_ORDER="BootOrderEmmc.dtbo"
		FLASH_ARGS=(
			--showlogs
			--network usb0
			"$TARGET"
			internal
		)
		;;
	*) echo "--storage must be nvme or emmc: ${storage}" >&2; exit 2 ;;
esac

if [[ -f "$INFO" && "$force" -eq 0 ]]; then
	echo "Flash images are already in ${IMAGE_DIR}:"
	sed 's/^/  /' "$INFO"
	echo "Run with --force to generate them again (also to change --module or --storage),"
	echo "or write them with:"
	echo "  agx32devkit-flash-image.sh -w ${WORK_DIR}"
	exit 0
fi

for f in "$PIN_LIST" "$DEV_SCRIPT"; do
	if [[ ! -f "$f" ]]; then
		echo "Missing ${f}. Keep it next to this script." >&2
		exit 1
	fi
done

if [[ "$(id -u)" -ne 0 ]]; then
	exec sudo WORK_DIR="$WORK_DIR" BOARDID="$BOARDID" FAB="$FAB" BOARDSKU="$BOARDSKU" \
		BOARDREV="$BOARDREV" CHIP_SKU="$CHIP_SKU" FUSELEVEL="$FUSELEVEL" RAMCODE_ID="$RAMCODE_ID" \
		JETSON_USER="$JETSON_USER" JETSON_PASSWORD="$JETSON_PASSWORD" \
		JETSON_HOSTNAME="$JETSON_HOSTNAME" JETSON_TIMEZONE="$JETSON_TIMEZONE" \
		CAN_BITRATE="$CAN_BITRATE" \
		bash "$0" "${args[@]}"
fi

exec > >(tee "$LOG") 2>&1
echo "Work directory: ${WORK_DIR}"
echo "Jetson AGX Orin Developer Kit, module ${module}, root file system on ${storage}"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y wget tar bzip2 lbzip2 libxml2 python3 bc ca-certificates python-is-python3 \
	qemu-user-static binfmt-support
if [[ ! -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]]; then
	systemctl restart systemd-binfmt || true
fi

cd "$WORK_DIR"

download() {
	local url="$1"
	local out="$2"
	if [[ -f "$out" ]]; then
		echo "Already downloaded: $out"
		return 0
	fi
	echo "Downloading $out"
	wget -c --show-progress -O "${out}.part" "$url"
	mv "${out}.part" "$out"
}

# chroot into the aarch64 root filesystem through qemu-user-static.
ROOTFS="${WORK_DIR}/Linux_for_Tegra/rootfs"
added_qemu=0

in_rootfs() {
	chroot "$ROOTFS" /usr/bin/env DEBIAN_FRONTEND=noninteractive LC_ALL=C "$@"
}

enter_rootfs() {
	mount -t proc proc "${ROOTFS}/proc"
	mount -t sysfs sys "${ROOTFS}/sys"
	mount --bind /dev "${ROOTFS}/dev"
	mount --bind /dev/pts "${ROOTFS}/dev/pts"
	# Name resolution for apt. The image keeps its own resolv.conf (a systemd-resolved link).
	# A .agx copy left by an interrupted run is the original, so keep it.
	if [[ -e "${ROOTFS}/etc/resolv.conf.agx" || -L "${ROOTFS}/etc/resolv.conf.agx" ]]; then
		rm -f "${ROOTFS}/etc/resolv.conf"
	elif [[ -e "${ROOTFS}/etc/resolv.conf" || -L "${ROOTFS}/etc/resolv.conf" ]]; then
		mv "${ROOTFS}/etc/resolv.conf" "${ROOTFS}/etc/resolv.conf.agx"
	fi
	if [[ -f /run/systemd/resolve/resolv.conf ]]; then
		cp /run/systemd/resolve/resolv.conf "${ROOTFS}/etc/resolv.conf"
	else
		cp -L /etc/resolv.conf "${ROOTFS}/etc/resolv.conf"
	fi
	# Keep package scripts from starting services inside the chroot.
	printf '#!/bin/sh\nexit 101\n' > "${ROOTFS}/usr/sbin/policy-rc.d"
	chmod +x "${ROOTFS}/usr/sbin/policy-rc.d"
	if [[ ! -e "${ROOTFS}/usr/bin/qemu-aarch64-static" ]]; then
		cp /usr/bin/qemu-aarch64-static "${ROOTFS}/usr/bin/"
		added_qemu=1
	fi
}

leave_rootfs() {
	local m
	for m in dev/pts dev sys proc; do
		if mountpoint -q "${ROOTFS}/${m}"; then
			umount -l "${ROOTFS}/${m}"
		fi
	done
	rm -f "${ROOTFS}/usr/sbin/policy-rc.d"
	if [[ -e "${ROOTFS}/etc/resolv.conf.agx" || -L "${ROOTFS}/etc/resolv.conf.agx" ]]; then
		rm -f "${ROOTFS}/etc/resolv.conf"
		mv "${ROOTFS}/etc/resolv.conf.agx" "${ROOTFS}/etc/resolv.conf"
	fi
	if [[ "$added_qemu" -eq 1 ]]; then
		rm -f "${ROOTFS}/usr/bin/qemu-aarch64-static"
		added_qemu=0
	fi
}

# Stop before the long steps if this BSP does not have what the image generation relies on.
check_bsp() {
	local f missing=0
	for f in "${TARGET}.conf" "kernel/dtb/${BOOT_ORDER}" \
		tools/kernel_flash/l4t_initrd_flash.sh \
		tools/kernel_flash/flash_l4t_t234_nvme.xml \
		bootloader/generic/cfg/flash_t234_qspi.xml; do
		if [[ ! -e "$f" ]]; then
			echo "Missing in the BSP: Linux_for_Tegra/${f}" >&2
			missing=1
		fi
	done
	if ! grep -rqs ADDITIONAL_DTB_OVERLAY_OPT tools/kernel_flash; then
		echo "l4t_initrd_flash.sh in this BSP does not use ADDITIONAL_DTB_OVERLAY_OPT (boot order)." >&2
		missing=1
	fi
	return "$missing"
}

install_jetpack_runtime() {
	local l4t_installed l4t_pinned
	l4t_installed="$(in_rootfs dpkg-query -W -f '${Version}' nvidia-l4t-core)"
	l4t_pinned="$(sed -n 's/^nvidia-l4t-core=//p' "$PIN_LIST")"
	if [[ "$l4t_installed" != "$l4t_pinned" ]]; then
		echo "L4T in the image is ${l4t_installed} but ${PIN_LIST} expects ${l4t_pinned}." >&2
		echo "The BSP and the JetPack version list do not match." >&2
		return 1
	fi

	local source_list="${ROOTFS}/etc/apt/sources.list.d/nvidia-l4t-apt-source.list"
	if [[ ! -f "$source_list" ]]; then
		echo "Missing ${source_list}; apply_binaries.sh did not install the NVIDIA apt source." >&2
		return 1
	fi
	sed -i 's/<SOC>/t234/g' "$source_list"

	# Pin every JetPack package, and keep all other L4T packages at the BSP version.
	# The pins stay in the image so a later apt upgrade does not move the board off this version.
	# apt ignores files in preferences.d unless they have no extension or end in .pref.
	{
		echo "# JetPack ${JETPACK_VERSION} on L4T ${l4t_pinned}, written by agx32devkit-build-image.sh."
		echo "# Delete this file to allow upgrades to a newer JetPack."
		echo
		grep -vE '^(#|$)' "$PIN_LIST" | awk -F= '{print "Package: "$1"\nPin: version "$2"\nPin-Priority: 1001\n"}'
		printf 'Package: nvidia-l4t-*\nPin: version %s\nPin-Priority: 1001\n' "$l4t_pinned"
	} > "${ROOTFS}/etc/apt/preferences.d/${PIN_FILE_NAME}"

	in_rootfs apt-get update
	in_rootfs apt-get install -y "nvidia-jetpack-runtime=${JETPACK_VERSION}"
	in_rootfs apt-get clean
	echo "Installed nvidia-jetpack-runtime $(in_rootfs dpkg-query -W -f '${Version}' nvidia-jetpack-runtime)"
}

# Development packages, the same set as the A603 image, through the script
# that is also run by hand on boards flashed earlier.
install_jetpack_dev() {
	cp "$DEV_SCRIPT" "${ROOTFS}/tmp/jetson-install-dev.sh"
	in_rootfs JETPACK_VERSION="$JETPACK_VERSION" bash /tmp/jetson-install-dev.sh
	rm -f "${ROOTFS}/tmp/jetson-install-dev.sh"
}

# The board answers to <host name>.local on the same network, so it can be reached without its IP.
install_mdns() {
	in_rootfs apt-get update
	in_rootfs apt-get install -y avahi-daemon
	in_rootfs apt-get clean
	rm -rf "${ROOTFS}/var/lib/apt/lists/"*
}

configure_system() {
	in_rootfs locale-gen en_US.UTF-8
	echo "LANG=en_US.UTF-8" > "${ROOTFS}/etc/default/locale"
	cat > "${ROOTFS}/etc/default/keyboard" <<-'EOF'
		XKBMODEL="pc105"
		XKBLAYOUT="us"
		XKBVARIANT=""
		XKBOPTIONS=""
		BACKSPACE="guess"
	EOF
	if [[ ! -f "${ROOTFS}/usr/share/zoneinfo/${JETSON_TIMEZONE}" ]]; then
		echo "Unknown time zone: ${JETSON_TIMEZONE}" >&2
		return 1
	fi
	ln -sf "/usr/share/zoneinfo/${JETSON_TIMEZONE}" "${ROOTFS}/etc/localtime"
	echo "$JETSON_TIMEZONE" > "${ROOTFS}/etc/timezone"
	echo "Locale en_US.UTF-8, keyboard us, time zone ${JETSON_TIMEZONE}"
}

# CAN (can0) up at boot, with the same can-setup command as the A603 image.
# The developer kit has no CAN transceiver: an external 3.3 V one goes on the 40-pin header
# J30 (can0: RX pin 29, TX pin 31). These pins are GPIO by default, so can-setup.service
# writes the CAN pinmux at every boot.
install_can_setup() {
	in_rootfs apt-get update
	in_rootfs apt-get install -y devmem2 can-utils
	in_rootfs apt-get clean
	rm -rf "${ROOTFS}/var/lib/apt/lists/"*

	cat > "${ROOTFS}/etc/default/can-setup" <<EOF
# CAN at boot (can-setup.service). Change it with: sudo can-setup on|off|bitrate N
ENABLE=on
IFACE=can0
BITRATE=${CAN_BITRATE}
# Restart after bus-off, in ms (0 = stay off until brought down and up again).
RESTART_MS=100
# AGX Orin pinmux for can0 (NVIDIA developer guide, CAN): register=value.
# For can1 (RX pin 37, TX pin 33) set IFACE=can1 and
# PINMUX="0x0c303000=0xc400 0x0c303008=0xc458"
PINMUX="0x0c303010=0xc400 0x0c303018=0xc458"
EOF
	cat > "${ROOTFS}/usr/local/sbin/can-setup" <<'EOF'
#!/bin/bash
# CAN at boot on the AGX Orin Developer Kit. The setting is kept in /etc/default/can-setup.
#   can-setup                  show the current state
#   sudo can-setup on          bring CAN up now and at every boot
#   sudo can-setup off         bring CAN down now and at boot
#   sudo can-setup bitrate N   change the bitrate (e.g. 500000, 1000000) and apply it
#   can-setup --apply          apply the saved setting (can-setup.service at boot)
set -euo pipefail

CONF=/etc/default/can-setup
ENABLE=on
IFACE=can0
BITRATE=1000000
RESTART_MS=100
PINMUX=""
[[ -f "$CONF" ]] && . "$CONF"

need_root() {
	if [[ "$(id -u)" -ne 0 ]]; then
		echo "Run as root: sudo can-setup $*" >&2
		exit 1
	fi
}

up() {
	local reg i
	for reg in $PINMUX; do
		devmem2 "${reg%%=*}" w "${reg#*=}" > /dev/null
	done
	modprobe can
	modprobe can_raw
	modprobe mttcan
	for i in $(seq 1 20); do
		[[ -e "/sys/class/net/${IFACE}" ]] && break
		sleep 0.5
	done
	[[ -e "/sys/class/net/${IFACE}" ]] || { echo "${IFACE} not found after loading mttcan" >&2; exit 1; }
	ip link set "$IFACE" down
	ip link set "$IFACE" type can bitrate "$BITRATE" restart-ms "$RESTART_MS"
	ip link set "$IFACE" up
}

down() {
	if [[ -e "/sys/class/net/${IFACE}" ]]; then
		ip link set "$IFACE" down
	fi
}

show() {
	if [[ -e "/sys/class/net/${IFACE}" ]]; then
		ip -details link show "$IFACE" | sed -n '1p;/can state/p;/bitrate/p'
	else
		echo "${IFACE}: not present (mttcan not loaded)"
	fi
	echo "saved setting: ENABLE=${ENABLE} BITRATE=${BITRATE} (${CONF})"
}

save() {
	sed -i "s/^$1=.*/$1=$2/" "$CONF"
}

case "${1:-}" in
	"") show ;;
	--apply)
		if [[ "$ENABLE" == on ]]; then up; else down; fi
		;;
	on)
		need_root on
		save ENABLE on
		up
		show
		;;
	off)
		need_root off
		save ENABLE off
		down
		show
		;;
	bitrate)
		need_root bitrate
		[[ "${2:-}" =~ ^[0-9]+$ ]] || { echo "usage: can-setup bitrate N" >&2; exit 2; }
		save BITRATE "$2"
		BITRATE="$2"
		if [[ "$ENABLE" == on ]]; then up; fi
		show
		;;
	*)
		echo "usage: can-setup [on|off|bitrate N]" >&2
		exit 2
		;;
esac
EOF
	chmod 755 "${ROOTFS}/usr/local/sbin/can-setup"
	cat > "${ROOTFS}/etc/systemd/system/can-setup.service" <<'EOF'
[Unit]
Description=CAN at boot on the AGX Orin Developer Kit (can-setup)
After=systemd-modules-load.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/can-setup --apply

[Install]
WantedBy=multi-user.target
EOF
	mkdir -p "${ROOTFS}/etc/systemd/system/multi-user.target.wants"
	ln -sf /etc/systemd/system/can-setup.service \
		"${ROOTFS}/etc/systemd/system/multi-user.target.wants/can-setup.service"
	echo "CAN ${CAN_BITRATE} bit/s on can0 at boot (can-setup on|off|bitrate N)"
}

create_default_user() {
	if grep -q "^${JETSON_USER}:" "${ROOTFS}/etc/passwd"; then
		# apply_binaries.sh (nv_customize_rootfs.sh) links default.target to nv-oem-config.target
		# again on every run when it is missing, so a rerun brings back the first-boot setup.
		# Redo the bypass that l4t_create_default_user.sh does.
		rm -f "${ROOTFS}/etc/systemd/system/default.target"
		touch "${ROOTFS}/etc/nv/nvautoconfig"
		# The host name is written when the user is created, so apply a changed one here.
		echo "$JETSON_HOSTNAME" > "${ROOTFS}/etc/hostname"
		sed -i '/^127\.0\.1\.1[[:space:]]/d' "${ROOTFS}/etc/hosts"
		printf '127.0.1.1\t%s\n' "$JETSON_HOSTNAME" >> "${ROOTFS}/etc/hosts"
		echo "User ${JETSON_USER} already exists in the image; keeping it and skipping first-boot setup."
		return 0
	fi
	./tools/l4t_create_default_user.sh -u "$JETSON_USER" -p "$JETSON_PASSWORD" \
		-n "$JETSON_HOSTNAME" -a --accept-license
	echo "User ${JETSON_USER}, host name ${JETSON_HOSTNAME}, automatic login"
}

download "$BSP_URL" "$BSP_TBZ"
download "$ROOTFS_URL" "$ROOTFS_TBZ"

if [[ ! -x Linux_for_Tegra/flash.sh ]]; then
	echo "Extracting ${BSP_TBZ}"
	tar xf "$BSP_TBZ"
fi

if [[ ! -d Linux_for_Tegra/rootfs/etc ]]; then
	echo "Extracting root filesystem"
	tar xpf "$ROOTFS_TBZ" -C Linux_for_Tegra/rootfs/
fi

cd Linux_for_Tegra
check_bsp
./tools/l4t_flash_prerequisites.sh
./apply_binaries.sh

trap leave_rootfs EXIT
enter_rootfs
install_jetpack_runtime
install_jetpack_dev
configure_system
install_mdns
install_can_setup
leave_rootfs
trap - EXIT
create_default_user
if [[ -e "${ROOTFS}/etc/systemd/system/default.target" ]]; then
	echo "First-boot setup (oem-config) is still enabled in the image: ${ROOTFS}/etc/systemd/system/default.target" >&2
	exit 1
fi

# Never leave images of another module or storage behind (also after an interrupted run).
rm -f "$INFO"
rm -rf "$IMAGE_DIR"

if [[ "$with_board" -eq 1 ]]; then
	apx_speed=""
	for vendor in /sys/bus/usb/devices/*/idVendor; do
		[[ -f "$vendor" ]] || continue
		[[ "$(cat "$vendor")" == "0955" ]] || continue
		dir="$(dirname "$vendor")"
		prod="$(cat "${dir}/idProduct")"
		case "$prod" in
			7023|7223)
				apx_speed="$(cat "${dir}/speed")"
				echo "Found NVIDIA APX 0955:${prod} at $(basename "$dir") speed=${apx_speed}"
				break
				;;
		esac
	done
	if [[ "$apx_speed" != "480" ]]; then
		echo "--with-board needs the board in REC at 480 Mbps. Connect it and run again." >&2
		lsusb -t || true
		exit 1
	fi
	echo 2048 > /sys/module/usbcore/parameters/usbfs_memory_mb
	echo -1 > /sys/module/usbcore/parameters/autosuspend
	# Set values would be used instead of reading the board.
	unset BOARDID FAB BOARDSKU BOARDREV CHIP_SKU FUSELEVEL RAMCODE_ID RAMCODE
else
	# flash.sh takes RAMCODE as a number: the last byte of RAMCODE_ID, which is hexadecimal.
	# RAMCODE_ID itself must not reach flash.sh: it wins over RAMCODE and is passed on as is,
	# and tegraflash then fails on int('00:00:00:03').
	RAMCODE="$((16#${RAMCODE_ID##*:}))"
	echo "Generating without the board: BOARDID=${BOARDID} FAB=${FAB} BOARDSKU=${BOARDSKU}" \
		"BOARDREV=${BOARDREV} CHIP_SKU=${CHIP_SKU} FUSELEVEL=${FUSELEVEL}" \
		"RAMCODE_ID=${RAMCODE_ID} RAMCODE=${RAMCODE}"
	unset RAMCODE_ID
	export BOARDID FAB BOARDSKU BOARDREV CHIP_SKU FUSELEVEL RAMCODE
fi

# The boot order overlay makes UEFI start the storage written here even when the other one
# still holds an older system. It must be given when the images are generated.
ADDITIONAL_DTB_OVERLAY_OPT="$BOOT_ORDER" \
	./tools/kernel_flash/l4t_initrd_flash.sh --no-flash "${FLASH_ARGS[@]}"

if [[ ! -f "$IMAGE" ]]; then
	echo "Image generation finished but ${IMAGE} is missing. Check ${LOG}." >&2
	exit 1
fi

if [[ "$with_board" -eq 1 ]]; then
	echo
	# The board read leaves cvm.bin (EEPROM) and chip_info.bin_bak (chip) in bootloader/.
	echo "Board identity read during this run. Pass any value that differs from the defaults as an environment variable:"
	(
		cd bootloader
		if [[ -f cvm.bin && -f chip_info.bin_bak ]]; then
			echo "  BOARDID=$(./chkbdinfo -i cvm.bin)"
			echo "  FAB=$(./chkbdinfo -f cvm.bin)"
			echo "  BOARDSKU=$(./chkbdinfo -k cvm.bin)"
			echo "  BOARDREV=$(./chkbdinfo -r cvm.bin)"
			echo "  CHIP_SKU=$(./chkbdinfo -C chip_info.bin_bak)"
			echo "  RAMCODE_ID=$(./chkbdinfo -R chip_info.bin_bak)"
		else
			echo "  cvm.bin or chip_info.bin_bak is missing in $(pwd). Check ${LOG}." >&2
		fi
	)
fi

cat > "$INFO" <<EOF
STORAGE=${storage}
MODULE=${module}
CREATED=$(date '+%Y-%m-%d %H:%M')
EOF

echo
echo "Images are ready (module ${module}, ${storage}). Put the board in recovery mode: with the power off, hold Force Recovery,"
echo "press and release Power, then release Force Recovery. When lsusb -t shows 480M, run:"
echo "  agx32devkit-flash-image.sh -w ${WORK_DIR}"
