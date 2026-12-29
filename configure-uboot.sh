#!/bin/sh

# U-Boot configuration script for Spectrum SAX1V1K

# Author: Lanchon (https://github.com/Lanchon)
# Date: 2024-09-18
# License: GPL v3 or newer

# This script builds upon prior scripts by:
# - Paul Francis Nel (https://github.com/MeisterLone/Askey-RT5010W-D187-REV6/blob/master/Patch/open.sh)
# - Connor Yoon (https://github.com/gotofbi/Qualcommax_NSS_sax1v1k/blob/main/open.sh)

# This script can be ran on stock and official OpenWrt firmwares.
# It is designed to either be copied to the device or be directly pasted on a serial or ssh shell.

# WARNING: Some serial terminals (eg: gtkterm) misbehave if a large volume of text is pasted.
# If available, prefer to use commands such as "send file", "send raw file", or equivalent.

# WARNING: The applied U-Boot configuration reads and/or writes to certain partitions during boot:
# - #18 'HLOS' (slot 0 kernel)
# - #19 'HLOS_1' (slot 1 kernel)
# - #36 'rsvd_5' (recovery OS)
# This script verifies that the GPT is exactly as expected before applying the U-Boot configuration,
# which then accesses these partitions by their absolute sector numbers within the area of the eMMC.
# If you repartition the device afterwards, make sure you do not modify these partitions in any way.

# WARNING: The Spectrum SAX1V1K has secure boot enabled. If Qualcomm's secure boot chain verifies
# the GPT, then any change at all in the GPT will brick the device. (Note that Qualcomm's secure
# boot chain for Android indeed verifies the GPT.)

error() {
  echo
  echo -e "ERROR:" "$@"
  echo "press ctrl+c to stop..."
  cat > /dev/null
  echo
  exit 1
}

pause() {
  echo -e "WARNING:" "$@"
  echo "enter 'yes' to continue or ctrl+c to stop..."
  while true; do
    if [[ "$( head -n1 )" == "yes" ]]; then break; fi
  done
  echo
}

# Hashes main GPT skipping header CRCs and partition GUIDs
# Assumes standard GPT size with 128 entries of 128 bytes each
hash_gpt() {
  {
    dd bs=1 count=$(( 0x210 )) 2> /dev/null
    dd bs=1 skip=4 count=0 2> /dev/null     # skip CRC at 0x210
    dd bs=1 count=$(( 0x258 - 0x214 )) 2> /dev/null
    dd bs=1 skip=4 count=0 2> /dev/null     # skip CRC at 0x258
    dd bs=1 count=$(( 0x400 - 0x25c )) 2> /dev/null

    # entries in partition array at 0x400
    local n=$(( (0x4400 - 0x400) / 0x80 ))
    while [[ $n != 0 ]]; do
      dd bs=1 count=$(( 0x10 )) 2> /dev/null
      dd bs=1 skip=16 count=0 2> /dev/null  # skip GUID at 0x10
      dd bs=1 count=$(( 0x60 )) 2> /dev/null
      n=$(( n - 1 ))
    done
  } | md5sum | cut -d' ' -f1
}

get_uboot_version_string() {
  if [[ "$( strings -n10 "$1" | grep -E "U-Boot [0-9]+[.][0-9]+" | wc -l )" == "1" ]]; then
    strings -n10 "$1" | grep -E "U-Boot [0-9]+[.][0-9]+"
  else
    echo "unknown"
  fi
}

configure_uboot() {

echo
echo "starting configuration script..."
echo
echo

# Check GPT

local gpt_hash="$( dd if=/dev/mmcblk0 bs=512 count=34 2> /dev/null | hash_gpt )"
echo "generalized GPT hash: $gpt_hash"

case "$gpt_hash" in
  c91c4fcf647afb683cceab7ac5c54e96) ;;
  *) error "unknown generalized GPT hash\n""dump GPT (first 17408 bytes of /dev/mmcblk0) and contact support forum" ;;
esac
echo "found known GPT"
echo

# Check U-Boot

local uboot_slot=""
if [[ -e "/proc/boot_info/0:APPSBL/primaryboot" ]]; then
  uboot_slot="$( cat "/proc/boot_info/0:APPSBL/primaryboot" )"
  [[ "$uboot_slot" == "0" || "$uboot_slot" == "1" ]] || uboot_slot=""
fi

echo "U-Boot active slot: ${uboot_slot:-"unknown"}"

local uboot0_hash="$( cat /dev/mmcblk0p15 | md5sum | cut -d' ' -f1 )"
local uboot1_hash="$( cat /dev/mmcblk0p16 | md5sum | cut -d' ' -f1 )"

local uboot_hash
local uboot_part
local uboot_copy_cmd=""
if [[ "$uboot0_hash" != "$uboot1_hash" ]]; then
  echo "contents of U-Boot slots 0 and 1 do not match"
  echo "U-Boot version string, slot 0: $( get_uboot_version_string /dev/mmcblk0p15 )"
  echo "U-Boot version string, slot 1: $( get_uboot_version_string /dev/mmcblk0p16 )"
  echo "U-Boot hash, slot 0: $uboot0_hash"
  echo "U-Boot hash, slot 1: $uboot1_hash"
  case "$uboot_slot" in
    0) uboot_hash="$uboot0_hash" ;;
    1) uboot_hash="$uboot1_hash" ;;
    *) error "U-Boot slots differ and the active slot could not be determined\n""contact support forum with this log" ;;
  esac
  uboot_part="/dev/mmcblk0p$(( 15 + uboot_slot ))"
  local uboot_part_inactive="/dev/mmcblk0p$(( 15 + (1 - uboot_slot) ))"
  uboot_copy_cmd="dd if=$uboot_part of=$uboot_part_inactive"
else
  echo "contents of U-Boot slots 0 and 1 match"
  uboot_hash="$uboot0_hash"
  uboot_part="/dev/mmcblk0p15"
fi
echo

echo "active U-Boot version string: $( get_uboot_version_string "$uboot_part" )"
echo "active U-Boot hash: $uboot_hash"
echo

local uboot_label
local uboot_hack=""
local uboot_net_init=""
local uboot_downgradable=""
case "$uboot_hash" in
  f3066582267c857e24097b4aecd3e9a1)
    uboot_label="1.3.3 [spf11.1_csu2] Dec 09 2020 (variant f306)"
    uboot_hack="mw 4a910cd0 0a000007 1; mw 4a91dc6c 0a000006 1"
    uboot_net_init="go 4a96433c"
    ;;
  ab709449c98f89cfa57e119b0f37b388)
    uboot_label="1.3.3 [spf11.1_csu2] Jan 27 2021 (variant ab70)"
    uboot_hack="mw 4a911044 0a000007 1; mw 4a91dfdc 0a000006 1"
    uboot_net_init="go 4a9647cc"
    ;;
  d75be109e242ee8923cb45f1cb082f83)
    uboot_label="1.3.3 [spf11.1_csu2] Apr 22 2021 (variant d75b, untested)"
    uboot_hack="mw 4a910f88 0a000007 1; mw 4a91df24 0a000006 1"
    uboot_net_init="go 4a964714"
    ;;
  7bc2f7766b270ea120495334cd1e5c56)
    uboot_label="1.5.0 [spf11.4_csu1] Feb 24 2022 (untested)"
    uboot_hack="mw 4a9115a8 0a000007 1; mw 4a91e514 0a000006 1"
    uboot_net_init="go 4a966ba4"
    ;;
  85ae38d2a62b124f431ba5baba6b42ad)
    uboot_label="1.5.1 [spf11.4_csu2] Jun 15 2022"
    uboot_hack="mw 4a9115c8 0a000007 1; mw 4a91e534 0a000006 1"
    uboot_net_init="go 4a966bc4"
    ;;
  baf03dfc53dde25c54a351091ae48b84)
    uboot_label="1.5.9 [spf11.5_cs] Aug 19 2024 (downgradable)"
    #uboot_hack="mw 4a912258 0a000007 1; mw 4a91f1c8 0a000006 1"
    ## This U-Boot version eagerly initializes the network; no explicit initialization is needed.
    ##uboot_net_init="go 4a9679f0"
    uboot_downgradable="yes"
    ;;
  39ad9e5d59f35e5060cb715e6bd7c693)
    uboot_label="1.5.12 [spf11.5_cs] Jan 29 2026 (downgradable)"
    uboot_downgradable="yes"
    ;;
  *)
    error "unknown U-Boot hash\n""dump U-Boot ($uboot_part) and contact support forum"
    ;;
esac
echo "found known U-Boot"
echo "U-Boot label: $uboot_label"
if [[ -z "$uboot_hack" ]]; then
  if [[ "$uboot_downgradable" == "yes" ]]; then
    error "this U-Boot version is unsupported but can be downgraded to a supported version"
  elif [[ "$uboot_downgradable" == "no" ]]; then
    error "this U-Boot version is unsupported and cannot be downgraded due to ARB protection"
  else
    error "unsupported U-Boot version\n""contact support forum with this log"
  fi
fi
echo
echo

# Update inactive U-Boot slot

if [[ -n "$uboot_copy_cmd" ]]; then

  echo "the inactive copy of U-Boot in slot $(( 1 - uboot_slot )) must be updated"
  echo "to match the active one with the following command:"
  echo "$uboot_copy_cmd"
  echo

  pause "about to update the inactive copy of U-Boot"

  if ! $uboot_copy_cmd || { command -v sync >/dev/null && ! sync; }; then
    error "could not update the inactive copy of U-Boot\n""contact support forum with this log"
  fi
  echo

  echo "success"
  echo
  echo

fi

# Configure U-Boot environment

pause "about to configure U-Boot environment"

if [[ ! -f /etc/fw_env.config ]]; then
  echo "/dev/mmcblk0p14 0x0 0x40000 0x40000 1" > /etc/fw_env.config
fi


## Boot stages

### Stage 1: Allow U-Boot shell access via serial port

fw_setenv boot_stage1 'echo "Hit Ctrl+C for shell..."; sleep 2 || exit; run boot_stage1_ok'
fw_setenv boot_stage1_ok 'run boot_stage2'

### Stage 2: Choose boot path based on state of RESET button

fw_setenv boot_stage2 'if itest *1022004 == 0; then echo "## Info: button pressed, boot paused"; base; sleep 1; while itest *1022004 == 0; do true; done; base; run boot_stage2_pause; else echo "## Info: button not pressed"; run boot_stage2_button_none; fi'
fw_setenv boot_stage2_pause 'echo "Click button for recovery, hold for active boot slot switch..."; while itest *1022004 != 0; do true; done; base; sleep 3; if itest *1022004 == 0; then run boot_stage2_button_hold; else run boot_stage2_button_click; fi'

fw_setenv boot_stage2_button_none 'run boot_stage3'
fw_setenv boot_stage2_button_click 'run boot_stage4'
fw_setenv boot_stage2_button_hold 'run boot_switch_active_slot && run boot_stage3'

### Stage 3: Attempt to boot main OS, or continue to recovery OS on error

fw_setenv boot_stage3 'echo "## Info: booting main OS..."; sleep 1 || exit; run boot_main; echo "## Error: main OS boot failed"; echo; run boot_stage3_fail'
fw_setenv boot_stage3_fail 'run boot_stage4'

### Stage 4: Attempt to boot recovery OS, or continue to TFTP boot on error

fw_setenv boot_stage4 'echo "## Info: booting recovery OS..."; sleep 1 || exit; run boot_recovery; echo "## Error: recovery OS boot failed"; echo; run boot_stage4_fail'
fw_setenv boot_stage4_fail 'run boot_stage5'

### Stage 5: Attempt to boot from TFTP server

fw_setenv boot_stage5 'echo "## Info: booting via TFTP..."; sleep 1 || exit; run boot_tftp; echo "## Error: TFTP boot failed"'


## Manual commands

### Boot main OS

fw_setenv boot_main 'if test "$boot_active_slot" = "1"; then SLOT=1; else SLOT=0; fi; run boot_slot'

fw_setenv boot_slot 'run boot_set_slot_$SLOT || exit; run boot_set_type_squashfs; run boot_hack; mmc read 44000000 "$KERNEL" 0x4000 && bootm'
# Sector 0x8A22 is the start of mmcblk0p18 'HLOS' (contains the slot 0 kernel):
fw_setenv boot_set_slot_0 'KERNEL=0x8A22; ROOTFS=/dev/mmcblk0p20; OVERLAY=rootfs_data'
# Sector 0xCA22 is the start of mmcblk0p19 'HLOS_1' (contains the slot 1 kernel):
fw_setenv boot_set_slot_1 'KERNEL=0xCA22; ROOTFS=/dev/mmcblk0p22; OVERLAY=rootfs_data_1'

fw_setenv boot_switch_active_slot 'if run boot_switch_active_slot_ram && saveenv; then echo "## Info: switched active boot slot to: $boot_active_slot"; else echo "## Error: could not switch active boot slot"; false; fi'
fw_setenv boot_switch_active_slot_ram 'if test "$boot_active_slot" = 1; then setenv boot_active_slot 0; elif test "$boot_active_slot" = 0; then setenv boot_active_slot 1; else false; fi'

### Boot recovery OS

# Sector 0x4F9E22 is the start of mmcblk0p36 'rsvd_5' (contains the recovery OS and the boot interrupt flag in its last sector):
fw_setenv boot_recovery 'run boot_set_type_initramfs; run boot_hack; mmc read 44000000 0x4F9E22 0x10000 && bootm'

### Boot from TFTP server

fw_setenv boot_tftp 'run boot_set_type_initramfs; run boot_set_ip; run boot_hack; run boot_net_init; tftpboot recovery.img && bootm'

### Write recovery OS partition from TFTP server

# Sector 0x4F9E22 is the start of mmcblk0p36 'rsvd_5' (contains the recovery OS and the boot interrupt flag in its last sector):
fw_setenv boot_write_recovery_from_tftp 'run boot_set_type_initramfs; run boot_set_ip; run boot_hack; run boot_net_init; tftpboot recovery.img || exit; echo; echo "WILL WRITE RECOVERY IN 30s..."; sleep 30 || exit; mmc write 44000000 0x4F9E22 0x10000'


## Shared auxiliary functions

fw_setenv boot_set_ip 'setenv ipaddr 192.168.1.1; setenv netmask 255.255.255.0; setenv serverip 192.168.1.2'

fw_setenv boot_set_type_initramfs 'setenv loadaddr 44000000; setenv bootargs console=ttyMSM0,115200n8 $EXTRAARGS'
fw_setenv boot_set_type_squashfs 'setenv loadaddr 44000000; setenv bootargs console=ttyMSM0,115200n8 root=$ROOTFS rootwait fstools_overlay_name=$OVERLAY $EXTRAARGS'


## Signal dual firmware slot support

fw_setenv boot_dual_slot_support '2'


## U-Boot hack (WARNING: depends on U-Boot version!)

fw_setenv boot_hack "$uboot_hack"

if [[ -n "$uboot_net_init" ]]; then
  fw_setenv boot_net_init 'if test "$NET_INIT" != "1"; then '"$uboot_net_init"'; NET_INIT=1; echo; echo "## Info: waiting for network..."; sleep 5 || exit; fi'
else
  fw_setenv boot_net_init '#nop'
fi


echo "success"
echo
echo

# Configure 'bootcmd'

local bootcmd="run boot_stage1"

if [[ "$( fw_printenv bootcmd )" != "bootcmd=$bootcmd" ]]; then

  echo "the new boot code has been configured but not activated"
  echo
  echo "the current boot command is:"
  fw_printenv bootcmd
  echo
  echo "to activate the new code, it needs to be set to:"
  echo "bootcmd=$bootcmd"
  echo

  pause "about to set 'bootcmd' to activate the new code"

  fw_setenv bootcmd "$bootcmd"

  echo "success"
  echo
  echo

fi

# Clean up old boot code

if fw_printenv setup_and_boot > /dev/null 2>&1; then

  echo "it seems that this device has older boot code configured"
  echo
  echo "the code in these U-Boot variables is no longer needed:"
  echo "  fix_uboot, read_hlos_emmc, set_custom_bootargs, setup_and_boot"
  echo

  pause "do you want to delete these variables? (recommended)"

  fw_setenv fix_uboot
  fw_setenv read_hlos_emmc
  fw_setenv set_custom_bootargs
  fw_setenv setup_and_boot

  echo "success"
  echo
  echo

fi

if fw_printenv boot_stage2_flag_read > /dev/null 2>&1; then

  echo "it seems that this device has older boot code configured"
  echo
  echo "the code in these U-Boot variables is no longer needed:"
  echo "  boot_queue_recovery, boot_queue_recovery_cancel,"
  echo "  boot_stage2_flag_read, boot_stage2_flag_write,"
  echo "  boot_stage2_choose, boot_stage2_try, boot_stage2_skip,"
  echo "  boot_stage2_ok, boot_stage2_fail"
  echo

  pause "do you want to delete these variables? (recommended)"

  fw_setenv boot_queue_recovery
  fw_setenv boot_queue_recovery_cancel
  fw_setenv boot_stage2_flag_read
  fw_setenv boot_stage2_flag_write
  fw_setenv boot_stage2_choose
  fw_setenv boot_stage2_try
  fw_setenv boot_stage2_skip
  fw_setenv boot_stage2_ok
  fw_setenv boot_stage2_fail

  echo "success"
  echo
  echo

fi

# Notes

echo "notes:"
echo
echo "this script does NOT install main or recovery OSes"
echo "you have to do that yourself to complete the installation"
echo
echo "if you have serial console access you can type:"
echo "- 'ctrl+c' during boot to access the U-Boot shell"
echo "- 'run boot_tftp' to boot via TFTP"
echo "- 'run boot_write_recovery_from_tftp' to flash the recovery OS"
echo "- 'run boot_recovery' to boot the recovery OS"
echo
echo "in OpenWrt you can flash a recovery image by typing:"
echo "- 'dd if=recovery.img of=/dev/mmcblk0p36'"
echo
echo

}

configure_uboot "$@"

