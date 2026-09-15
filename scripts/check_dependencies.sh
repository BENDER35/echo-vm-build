#!/bin/bash

source ./scripts/architecture.sh

function check_dependencies {
    log "INFO" "Checking dependencies..."
    
    # We can check either the command name or the debian package name
    local REQUIRED_DEPS=(
        "debootstrap" "chroot" "rsync" "qemu-utils"
        "xz-utils" "kpartx" "btrfs-progs" "uuid-runtime"
    )
    
    for DEP in "${REQUIRED_DEPS[@]}"; do
        check_command "$DEP"
    done

    prepare_architectures "${ARCHS[@]}"
    
    log "SUCCESS" "All dependencies are satisfied"
}
