#!/bin/bash
# shellcheck disable=SC2154,SC2034

# Global variables for the trap cleanup (will be set as needed)
TEMP_GLOBAL=""
LOOPDEV_GLOBAL=""

function cleanup {
    local EXIT_CODE=$?
    if [ $EXIT_CODE -ne 0 ]; then
        log "WARNING" "Script exited with error $EXIT_CODE. Cleaning up..."
    fi

    if [ "${#MOUNTED_CHROOTS[@]}" -gt 0 ]; then
        local mounted_roots=("${MOUNTED_CHROOTS[@]}")
        local i

        for (( i=${#mounted_roots[@]} - 1; i >= 0; i-- )); do
            if [ -n "${mounted_roots[$i]}" ] && [ -d "${mounted_roots[$i]}" ]; then
                log "INFO" "Cleaning up chroot mounts in ${mounted_roots[$i]}..."
                _umount "${mounted_roots[$i]}" || true
            fi
        done

        MOUNTED_CHROOTS=()
    fi

    if [ -n "$TEMP_GLOBAL" ] && [ -d "$TEMP_GLOBAL" ]; then
        log "INFO" "Cleaning up mount points in $TEMP_GLOBAL..."
        # Try to unmount everything under $TEMP_GLOBAL
        _umount "$TEMP_GLOBAL" || true
        
        # Check for specific partitions that might be mounted separately
        mountpoint -q "$TEMP_GLOBAL/boot/efi" 2>/dev/null \
            && umount -l "$TEMP_GLOBAL/boot/efi" || true
        mountpoint -q "$TEMP_GLOBAL/boot" 2>/dev/null \
            && umount -l "$TEMP_GLOBAL/boot" || true
        mountpoint -q "$TEMP_GLOBAL/home" 2>/dev/null \
            && umount -l "$TEMP_GLOBAL/home" || true
        mountpoint -q "$TEMP_GLOBAL" 2>/dev/null \
            && umount -l "$TEMP_GLOBAL" || true
        
        rm -rf "$TEMP_GLOBAL"
        TEMP_GLOBAL=""
    fi

    if [ -n "$LOOPDEV_GLOBAL" ]; then
        log "INFO" "Cleaning up loop device $LOOPDEV_GLOBAL..."
        kpartx -d "$LOOPDEV_GLOBAL" 2>/dev/null || true
        losetup -d "$LOOPDEV_GLOBAL" 2>/dev/null || true
        LOOPDEV_GLOBAL=""
    fi
}
