#!/bin/bash
# Initialize the base system using debootstrap
source ./logging.sh
source ./exit_handler.sh
source ./mount_utils.sh

function bootstrap {
    local ARCH=$1
    local EDITION=$2
    local CODENAME=$3
    local VARIANT=$4
    local TARGET_DIR="${EDITION}-${ARCH}-${VARIANT}"
    
    log "INFO" "Starting bootstrap for ${EDITION}-${ARCH}"
    
    # If the target directory already exists, remove it to start fresh
    if [ -d "$TARGET_DIR" ]; then
        log "WARNING" "The directory $TARGET_DIR already exists. Removing it..."
        rm -rf "$TARGET_DIR" || error_exit "Unable to remove the directory $TARGET_DIR"
    fi
    
    log "INFO" "Creating the base system with debootstrap..."
    debootstrap --verbose --arch="$ARCH" --components=main,contrib,non-free,non-free-firmware \
                --include=gnupg2,nano,base-files,qemu-user-static \
                --exclude=parrot-core,debian-archive-keyring \
                "$CODENAME" "$TARGET_DIR" https://deb.parrot.sh/direct/parrot/
    
    log "INFO" "Customizing the base system..."
    _mount "$TARGET_DIR"
    chroot "$TARGET_DIR" bash -c "apt update && echo | apt -y install parrot-core" || \
        error_exit "Error during the installation of parrot-core package"
    
    mkdir -p "$TARGET_DIR/var/tmp" "$TARGET_DIR/tmp"
    _umount "$TARGET_DIR"
    
    # Clean the APT cache to reduce the final image size
    rm -rf "$TARGET_DIR/var/cache/apt/"* "$TARGET_DIR/var/lib/apt/lists/"*
    
    log "SUCCESS" "Bootstrap completed for ${EDITION}-${ARCH}-${VARIANT}"
}