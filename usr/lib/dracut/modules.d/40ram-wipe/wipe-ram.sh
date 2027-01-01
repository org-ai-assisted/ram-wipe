#!/bin/sh

## Copyright (C) 2023 - 2025 ENCRYPTED SUPPORT LLC <adrelanos@whonix.org>
## Copyright (C) 2023 - 2023 Friedrich Doku <friedrichdoku@gmail.com>
## See the file COPYING for copying conditions.

## style-ok: R-010 -- sourced by dracut, whose own shell options must not change.
## style-ok: no-safe-rm -- not available in the initramfs.

## Credits:
## First version by @friedy10.
## https://github.com/friedy10/dracut/blob/master/modules.d/40sdmem/wipe.sh

## Use '.' and not 'source' in 'sh'.
# shellcheck disable=SC1091
. /lib/ram-wipe-lib.sh

## systemd caches the disk encryption passphrase in the user keyring of root (@u), or
## if so configured, in the user-session (@us) or session (@s) keyring. The kernel
## keeps an expired key in RAM for several more minutes.
clear_keyring() {
   #local keyring keyctl_output

   for keyring in @u @us @s; do
      keyctl_output="$(keyctl clear "${keyring}" 2>&1)" && continue
      force_echo "wipe-ram.sh: Clearing keyring '${keyring}' failed: ${keyctl_output}"
      wipe_complete=no
   done
   ## The kernel wipes the removed keys in the background, some milliseconds later.
   sleep 1
}

## Files on a tmpfs stay in RAM until deleted. Nothing unmounts these two. systemd
## unmounts every other tmpfs, including those below /run.
clear_tmpfs() {
   #local directory entry rm_output
   directory="$1"

   [ "$(stat -f -c %T -- "${directory}" 2>/dev/null)" = "tmpfs" ] || return 0

   for entry in "${directory}"/* "${directory}"/.[!.]* "${directory}"/..?*; do
      ## The root file system this script is running from.
      case "${entry}" in
         /run/initramfs|/oldsys/run/initramfs)
            continue
            ;;
      esac
      ## A disk might still be mounted below. Both options are required to never
      ## delete from it: '--preserve-root=all' if "${entry}" itself is the mount
      ## point, '--one-file-system' if the mount point is further below.
      ## style-ok: lpe-home-recursive-write -- runs at shutdown, when no user process is left.
      rm_output="$(rm -r -f --one-file-system --preserve-root=all -- "${entry}" 2>&1)" && continue
      ## An empty directory that is a mount point cannot be deleted, and holds no
      ## data. systemd leaves /run/credentials behind like this.
      ## '-b' keeps a file name that is only a newline visible to "$()".
      [ -z "$(ls -A -b -- "${entry}" 2>&1)" ] && continue
      force_echo "wipe-ram.sh: ${rm_output}"
      wipe_complete=no
   done
}

drop_caches() {
   sync
   ## https://gitlab.tails.boum.org/tails/tails/-/blob/master/config/chroot_local-includes/usr/local/lib/initramfs-pre-shutdown-hook
   ### Ensure any remaining disk cache is erased by Linux' memory poisoning
   printf '%s\n' 3 > /proc/sys/vm/drop_caches
   sync
}

ram_wipe() {
   ## 'local' is unavailable in 'sh'.
   #local kernel_wiperam_setting wipe_complete tmpfs_directory dmsetup_actual_output dmsetup_expected_output

   ## getarg returns the last parameter only.
   kernel_wiperam_setting="$(getarg wiperam)"

   if [ "${kernel_wiperam_setting}" = "skip" ]; then
      force_echo "wipe-ram.sh: Skip, because wiperam=skip kernel parameter detected, OK."
      return 0
   fi

   force_echo "wipe-ram.sh: RAM extraction attack defense... Starting RAM wipe pass during shutdown..."

   wipe_complete=yes
   clear_keyring
   ## dracut moves the mounts of the stopped system to /oldsys, unless systemd has
   ## already moved them.
   for tmpfs_directory in /run /dev/shm /oldsys/run /oldsys/dev/shm; do
      clear_tmpfs "${tmpfs_directory}"
   done
   drop_caches

   if [ "${wipe_complete}" = "yes" ]; then
      force_echo "wipe-ram.sh: RAM wipe pass completed, OK."
   else
      force_echo "wipe-ram.sh: Some files or keys in RAM could not be deleted! RAM wipe incomplete!"
   fi

   ## In theory might be better to check this beforehand, but the test is
   ## really fast.
   force_echo "wipe-ram.sh: Checking if there are still mounted encrypted disks..."

   ## TODO: use 'timeout'?
   dmsetup_actual_output="$(dmsetup ls --target crypt 2>&1)"
   dmsetup_expected_output="No devices found"

   if [ "${dmsetup_actual_output}" = "${dmsetup_expected_output}" ]; then
      force_echo "wipe-ram.sh: Success, there are no more mounted encrypted disks, OK."
   elif [ "${dmsetup_actual_output}" = "" ]; then
      force_echo "wipe-ram.sh: Success, there are no more mounted encrypted disks, OK."
   else
      ## dracut should unmount the root encrypted disk cryptsetup luksClose during shutdown
      ## https://github.com/dracutdevs/dracut/issues/1888
      force_echo "\
wipe-ram.sh: There are still mounted encrypted disks! RAM wipe incomplete!

debugging information:
dmsetup_expected_output: '${dmsetup_expected_output}'
dmsetup_actual_output: '${dmsetup_actual_output}'"
      ## How else could the user be informed that something is wrong?
      sleep 5
   fi
}

ram_wipe
