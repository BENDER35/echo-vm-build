#!/bin/bash
# Initialize the base system using debootstrap

function bootstrap {
    local ARCH=$1
    local EDITION=$2
    local CODENAME=$3
    local VARIANT=$4
    local TARGET_DIR="${EDITION}-${ARCH}-${VARIANT}"
    
    local HOST_ARCH=$(dpkg --print-architecture)
    
    log "INFO" "Starting bootstrap for ${EDITION}-${ARCH}"
    
    if [ -d "$TARGET_DIR" ]; then
        log "WARNING" "The directory $TARGET_DIR already exists. Removing it..."
        rm -rf "$TARGET_DIR" || error_exit "Unable to remove the directory $TARGET_DIR"
    fi
    
    if [ "$HOST_ARCH" != "$ARCH" ] && [ "$ARCH" == "arm64" ]; then
        log "INFO" "Cross-building using --foreign"
        
        debootstrap --verbose --foreign --arch="$ARCH" --components=main,contrib,non-free,non-free-firmware \
                    --include=gnupg2,nano,base-files \
                    --exclude=parrot-core,debian-archive-keyring \
                    "$CODENAME" "$TARGET_DIR" https://${MIRROR}
                    
        log "INFO" "Trying to copy qemu-aarch64-static to the target..."
        cp /usr/bin/qemu-aarch64-static "$TARGET_DIR/usr/bin/"
        
        chroot "$TARGET_DIR" /debootstrap/debootstrap --second-stage
        
    else
        debootstrap --verbose --arch="$ARCH" --components=main,contrib,non-free,non-free-firmware \
                    --include=gnupg2,nano,base-files \
                    --exclude=parrot-core,debian-archive-keyring \
                    "$CODENAME" "$TARGET_DIR" https://${MIRROR}
    fi
    
    log "INFO" "Customizing the base system..."
    _mount "$TARGET_DIR"
    
    chroot "$TARGET_DIR" bash -c "apt update && echo | apt -y install parrot-core" || \
        error_exit "Error during the installation of parrot-core package"
    
    mkdir -p "$TARGET_DIR/var/tmp" "$TARGET_DIR/tmp"
    _umount "$TARGET_DIR"
    
    rm -rf "$TARGET_DIR/var/cache/apt/"* "$TARGET_DIR/var/lib/apt/lists/"*
    
    log "SUCCESS" "Bootstrap completed for ${EDITION}-${ARCH}-${VARIANT}"
}