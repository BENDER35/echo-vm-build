#!/bin/bash

source ./logging.sh
source ./check_command.sh

function check_dependencies {
    log "INFO" "Checking dependencies..."
    
    # TODO: we need a check for uuid-runtime package
    local REQUIRED_COMMANDS=("debootstrap" "chroot" "rsync" "qemu-img" "qemu-nbd" "xz" "kpartx")
    
    for CMD in "${REQUIRED_COMMANDS[@]}"; do
        check_command "$CMD"
    done
    
    log "SUCCESS" "All dependencies are satisfied"
}
