#!/bin/bash
# Initialize the base system using debootstrap

function bootstrap {
    source ./scripts/include/build_vars.sh "$1" "$2" "$3"
    local CODENAME=$4
    
    # local HOST_ARCH=$(dpkg --print-architecture)
    
    log "INFO" "Starting bootstrap for ${EDITION}-${ARCH}"
    
    if [ -d "$TARGET_DIR" ]; then
        log "WARNING" "The directory $TARGET_DIR already exists. Removing it..."
        rm -rf "$TARGET_DIR" || error_exit "Unable to remove the directory $TARGET_DIR"
    fi
    
    debootstrap --verbose --arch="$ARCH" \
        --components=main,contrib,non-free,non-free-firmware \
        --include=gnupg2,nano,base-files \
        --exclude=parrot-core,debian-archive-keyring \
        "$CODENAME" "$TARGET_DIR" https://"${MIRROR}"
    
    log "INFO" "Customizing the base system..."
    _mount "$TARGET_DIR"
    
    chroot "$TARGET_DIR" bash -c "apt update && apt -y -o Dpkg::Options::=\"--force-confdef\" -o Dpkg::Options::=\"--force-confnew\" install parrot-core" || \
        error_exit "Error during the installation of parrot-core package"
    
    mkdir -p "$TARGET_DIR/var/tmp" "$TARGET_DIR/tmp"
    _umount "$TARGET_DIR"
    
    rm -rf "$TARGET_DIR/var/cache/apt/"* "$TARGET_DIR/var/lib/apt/lists/"*
    
    log "SUCCESS" "Bootstrap completed for ${EDITION}-${ARCH}-${VARIANT}"
}