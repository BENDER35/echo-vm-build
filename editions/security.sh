#!/bin/bash
# Configure the Security Edition by copying the base Home Edition and adding security-specific tools

source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh

function configure_security {
    local ARCH=$1
    local EDITION=$2
    local VARIANT=$3
    local HOME_DIR="home-$ARCH-$VARIANT"
    local TARGET_DIR="${EDITION}-${ARCH}-${VARIANT}"
    
    log "INFO" "Configuring Security Edition for ${ARCH} (${VARIANT})..."
    
    # Copy files from the Home Edition to create a base for the Security Edition
    # This ensures that the Security Edition inherits the base configuration from Home Edition
    if [ -d "$HOME_DIR" ]; then
        log "INFO" "Copying files from the Home Edition..."
        cp -rp --reflink=auto "$HOME_DIR"/. "$TARGET_DIR"/ || \
            error_exit "Unable to copy files from the Home Edition"
    else
        error_exit "Home Edition directory ($HOME_DIR) not found"
    fi
    
    _mount "$TARGET_DIR"

    REMOVE_PACKAGES=(
        "python3-azure-"
        "awscli-"
        "mingw-w64-"
    )
    
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get update && apt-get -y install parrot-tools-full gcc-mingw-w64-x86-64-posix g++-mingw-w64-x86-64-posix" \
        || error_exit "Error during the installation of security tools"

    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y remove --purge ${REMOVE_PACKAGES[*]}" \
        || log "WARNING" "Can't remove unwanted packages: ${REMOVE_PACKAGES[*]}"
    
    log "INFO" "Configuring the login manager..."
    chroot "$TARGET_DIR" bash -c "cp /etc/lightdm/slick-greeter-security.conf /etc/lightdm/slick-greeter.conf || true"
    
    log "INFO" "Cleaning up the system..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y autoremove --purge && apt-get clean" || \
        log "WARNING" "Error during system cleanup"
    
    # The following lines are commented out by default to disable Flatpak Postman installation.
    # They can be uncommented if Flatpak application installation is desired.
    #log "INFO" "Installing Flatpak applications..."
    #chroot "$TARGET_DIR" bash -c "flatpak -y install flathub com.getpostman.Postman" || \
    #    log "WARNING" "Error during the installation of Flatpak applications"
    
    log "INFO" "Disabling unnecessary services..."
    chroot "$TARGET_DIR" bash -c "systemctl disable postgres || true; systemctl disable gsad || true; systemctl disable redis-server || true; systemctl disable xrdp || true; systemctl disable opensnitch || true; systemctl disable ssh || true; systemctl disable dnsmasq || true"
    
    # Workaround for virtualbox-dkms bug where it creates a directory instead of a file
    if [ -d "$TARGET_DIR/etc/modprobe.d/virtualbox-dkms.conf" ]; then
        log "WARNING" "Removing invalid directory /etc/modprobe.d/virtualbox-dkms.conf"
        rm -rf "$TARGET_DIR/etc/modprobe.d/virtualbox-dkms.conf"
    fi

    if [ -n "$TARGET_DIR" ]; then
        find "$TARGET_DIR" -type d -name '__pycache__' -delete 2>/dev/null || true
        rm -f "$TARGET_DIR/root/.bash_history"
    fi
    
    _umount "$TARGET_DIR"
    
    log "SUCCESS" "Security Edition configuration completed!"
}