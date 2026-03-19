#!/bin/bash
# shellcheck disable=SC2154,SC2034

# Global variables for the trap cleanup (will be set as needed)
TEMP_GLOBAL=""
LOOPDEV_GLOBAL=""

function cleanup {
    local EXIT_CODE=$?
    if [ $EXIT_CODE -ne 0 ]; then
        log "WARNING" "Script exited with error $EXIT_CODE. Performing emergency cleanup..."
    fi

    if [ -n "$TEMP_GLOBAL" ] && [ -d "$TEMP_GLOBAL" ]; then
        log "INFO" "Cleaning up mount points in $TEMP_GLOBAL..."
        # Try to unmount everything under $TEMP_GLOBAL
        _umount "$TEMP_GLOBAL" || true
        
        # Check for specific partitions that might be mounted separately
        if mountpoint -q "$TEMP_GLOBAL/boot/efi" 2>/dev/null; then umount -l "$TEMP_GLOBAL/boot/efi" || true; fi
        if mountpoint -q "$TEMP_GLOBAL/home" 2>/dev/null; then umount -l "$TEMP_GLOBAL/home" || true; fi
        if mountpoint -q "$TEMP_GLOBAL" 2>/dev/null; then umount -l "$TEMP_GLOBAL" || true; fi
        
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
