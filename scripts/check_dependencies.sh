#!/bin/bash

function check_dependencies {
    log "INFO" "Checking dependencies..."
    
    # TODO: we need a check for uuid-runtime package
    local REQUIRED_COMMANDS=("debootstrap" "chroot" "rsync" "qemu-utils" "xz" "kpartx" "btrfs-progs")
    
    for CMD in "${REQUIRED_COMMANDS[@]}"; do
        check_command "$CMD"
    done
    
    log "SUCCESS" "All dependencies are satisfied"
}
