#!/bin/bash
# This script provides functions to mount and unmount directories in a Linux environment.
# It is designed to be used in a chroot environment, where certain system directories need to be available.

if [ -z "${MOUNTED_CHROOTS_INITIALIZED:-}" ]; then
    MOUNTED_CHROOTS=()
    MOUNTED_CHROOTS_INITIALIZED=1
fi

function _track_mount_root {
    local mount_root=$1
    local existing_root

    for existing_root in "${MOUNTED_CHROOTS[@]}"; do
        if [ "$existing_root" = "$mount_root" ]; then
            return
        fi
    done

    MOUNTED_CHROOTS+=("$mount_root")
}

function _untrack_mount_root {
    local mount_root=$1
    local remaining_roots=()
    local existing_root

    for existing_root in "${MOUNTED_CHROOTS[@]}"; do
        if [ "$existing_root" != "$mount_root" ]; then
            remaining_roots+=("$existing_root")
        fi
    done

    MOUNTED_CHROOTS=("${remaining_roots[@]}")
}

function _mount {
    log "INFO" "Mounting directories for $1"
    
    mkdir -p "$1/proc" "$1/sys" "$1/dev" "$1/run" "$1/tmp" "$1/var/tmp"
    _track_mount_root "$1"
    
    # Mount various pseudo-filesystems to provide required system information
    mount --bind /proc "$1/proc/" || error_exit "Unable to mount proc"
    mount --bind /sys "$1/sys/" || error_exit "Unable to mount sysfs"
    mount --bind /dev "$1/dev/" || error_exit "Unable to mount dev"
    
    # Ensure that the 'pts' directory exists before mounting devpts
    mkdir -p "$1/dev/pts/"
    mount --make-slave -t devpts devpts "$1/dev/pts/" \
        || error_exit "Unable to mount devpts"
    
    # Mount temporary file systems for runtime directories
    mount --make-slave -t tmpfs tmpfs "$1/run/" \
        || error_exit "Unable to mount tmpfs (run)"
    mkdir -p "$1/run/lock" \
        || error_exit "Unable to create runtime lock directory"
    mount --make-slave -t tmpfs tmpfs "$1/tmp/" \
        || error_exit "Unable to mount tmpfs (tmp)"
    mount --make-slave -t tmpfs tmpfs "$1/var/tmp/" \
        || error_exit "Unable to mount tmpfs (var/tmp)"
    
    log "SUCCESS" "Directories mounted"
}

function _umount {
    log "INFO" "Unmounting directories for $1"
    
    # Use lazy unmount (-l) to unmount directories, which is less aggressive than forcing a detach,
    # reducing the risk of errors if some resources are still in use
    umount -l "$1/dev/pts" 2>/dev/null || true
    umount -l "$1/dev" 2>/dev/null || true
    umount -l "$1/proc/sys/fs/binfmt_misc" 2>/dev/null || true
    umount -l "$1/proc" 2>/dev/null || true
    # This approach is necessary because kernel modules create hidden mount points in /sys
    # that prevent simple unmounting and block access to modules like nbd
    umount -dfR "$1/sys" 2>/dev/null \
        || true
    umount -l "$1/run" 2>/dev/null || true
    umount -l "$1/tmp" 2>/dev/null || true
    umount -l "$1/var/tmp" 2>/dev/null || true
    
    # This uses lsof to list open files; if there are any, it warns and waits
    if lsof +D "$1" 2>/dev/null; then
        log "WARNING" "Active processes in the chroot. Waiting 5 seconds..."
        sleep 5
        fuser -k -9 "$1" 2>/dev/null || true
    fi
    
    _untrack_mount_root "$1"
    log "SUCCESS" "Directories unmounted"
}
