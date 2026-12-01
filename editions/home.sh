#!/bin/bash

source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh

function configure_home {
    source ./scripts/include/build_vars.sh "$@"
    
    log "INFO" "Configuring Home Edition for ${ARCH} (${VARIANT})..."
    
    _mount "$TARGET_DIR"

    # Force dpkg to always accept the maintainer's version of configuration files
    # This prevents interactive prompts during package installations in non-interactive builds
    cat > "$TARGET_DIR/etc/apt/apt.conf.d/99force-conf" << 'EOF'
Dpkg::Options {
   "--force-confdef";
   "--force-confnew";
};
EOF

    # log "INFO" "Modernizing APT sources (deb822 format)..."
    # chroot "$TARGET_DIR" bash -c "yes | apt modernize-sources" || \
    #     log "WARNING" "Could not update APT sources with the new format"
    
    log "INFO" "Installing X11 packages..."
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get update && \
        apt-get -y install xserver-xorg-input-all && \
        apt-get -y install xserver-xorg-video-all" || \
        error_exit "Unable to install X11 packages"
    
    log "INFO" "Installing the kernel and GRUB..."
    local GRUB_PKG="grub-efi-$ARCH"
    if [[ "$BOOT_MODE" == "bios" && "$ARCH" == "amd64" ]]; then
        GRUB_PKG="grub-pc"
    fi
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y install \
        linux-image-$ARCH linux-headers-$ARCH $GRUB_PKG" || \
        error_exit "Error during the kernel installation"
    
    log "INFO" "Installing system packages..."
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "echo | DEBIAN_FRONTEND=noninteractive apt-get -y install \
        locales locales-all plymouth plymouth-themes tasksel \
        cryptsetup cryptsetup-nuke-password iw lvm2 mdadm parted \
        gpart bash-completion rng-tools5 haveged" || \
        error_exit "Error during the installation of system packages"
    
    # Install drivers and tools optimized for virtualized environments
    log "INFO" "Installing drivers for virtualized environments..."
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y install \
        qemu-guest-agent spice-vdagent spice-webdavd open-vm-tools-desktop" || \
        error_exit "Error during the installation of virtualization drivers"
    
    # Load list of packages for Home Edition
    if [[ -f "./settings/packages/home.sh" ]]; then
        source ./settings/packages/home.sh
    else
        error_exit "Packages './settings/packages/home.sh' not found"
    fi

    ALL_PACKAGES="${INSTALL_PACKAGES[*]} ${IGNORE_PACKAGES[*]}"
    
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y install ${ALL_PACKAGES}" \
        || error_exit "Unable to install the Desktop Environment: parrot-desktop-${VARIANT}"

    log "INFO" "Removing unwanted packages..."
    # Strip trailing hyphens for the remove command
    REMOVE_LIST=()
    for pkg in "${IGNORE_PACKAGES[@]}"; do
        REMOVE_LIST+=("${pkg%-}")
    done
    
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y remove --purge ${REMOVE_LIST[*]}" \
        || log "WARNING" "Can't remove unwanted packages"
    
    log "INFO" "Updating menu launchers..."
    chroot "$TARGET_DIR" bash -c "/usr/share/parrot-menu/update-launchers" || \
        log "WARNING" "Error updating menu launchers"
    
    log "INFO" "Configuring lightdm..."
    local GREETER_SRC="/etc/lightdm/slick-greeter-${EDITION}.conf"
    local GREETER_DST="/etc/lightdm/slick-greeter.conf"
    chroot "$TARGET_DIR" bash -c "cp $GREETER_SRC $GREETER_DST || true"
    
    log "INFO" "Final package upgrade..."
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get update && apt-get -y full-upgrade" || \
        log "WARNING" "Can't perform the packages update"
    
    # IMPORTANT: Clean up the system by removing unnecessary packages and cleaning the cache
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y autoremove --purge && apt-get clean" || \
        error_exit "Error during system cleanup"
   
    log "INFO" "Disabling unnecessary services..."
    for service in postgres gsad redis-server xrdp opensnitch ssh; do
        chroot "$TARGET_DIR" systemctl disable "$service" || true
    done

    # Workaround for virtualbox-dkms bug where it creates a directory instead of a file
    if [ -d "$TARGET_DIR/etc/modprobe.d/virtualbox-dkms.conf" ]; then
        log "WARNING" "Removing invalid directory /etc/modprobe.d/virtualbox-dkms.conf"
        rm -rf "$TARGET_DIR/etc/modprobe.d/virtualbox-dkms.conf"
    fi
    
    log "INFO" "Updating initramfs..."
    chroot "$TARGET_DIR" bash -c "update-initramfs -u" || \
        error_exit "Error updating initramfs"
    
    # Create a new user with a predefined password "parrot"
    log "INFO" "Creating user..."
    local USER_PASS
    USER_PASS="$(openssl passwd parrot)"
    chroot "$TARGET_DIR" bash -c "useradd -m -s /bin/bash -p '$USER_PASS' user" || \
        error_exit "Could not create 'user'"
    
    cat > "$TARGET_DIR/home/user/Desktop/password.txt" << EOF
Username: user
Password: parrot

Change password using the passwd command
EOF
    
    cat > "$TARGET_DIR/etc/hosts" << EOF
# Host addresses
127.0.0.1  localhost
127.0.1.1  parrot
::1        localhost ip6-localhost ip6-loopback
ff02::1    ip6-allnodes
ff02::2    ip6-allrouters
# Others
EOF
    
    echo -e "parrot" > "$TARGET_DIR/etc/hostname"
    
    # Add the user to various system groups for necessary permissions
    log "INFO" "Adding user to appropriate groups..."
    local USER_GROUPS
    USER_GROUPS=(
        dialout cdrom floppy sudo audio dip
        video plugdev netdev bluetooth lpadmin scanner docker
    )
    for group in "${USER_GROUPS[@]}"; do
        chroot "$TARGET_DIR" bash -c "getent group $group >/dev/null && adduser user $group || true"
    done
    
    log "INFO" "Configuring autologin..."
    local AUTOLOGIN_SESSION="$VARIANT"
    if [[ "$VARIANT" == "kde" ]]; then
        AUTOLOGIN_SESSION="plasma"
    fi
    # Use a drop-in config file (sed on lightdm.conf is fragile
    # because the commented #autologin-user= line may not exist in the default config)
    mkdir -p "$TARGET_DIR/etc/lightdm/lightdm.conf.d"
    cat > "$TARGET_DIR/etc/lightdm/lightdm.conf.d/50-autologin.conf" <<EOF
[Seat:*]
autologin-user=user
autologin-user-timeout=0
autologin-session=$AUTOLOGIN_SESSION
EOF
    
    log "INFO" "Configuring passwordless sudo..."
    chroot "$TARGET_DIR" bash -c "echo 'user ALL=(ALL) NOPASSWD: ALL' \
        > /etc/sudoers.d/20-parrot-virtual"
    
    # Remove Python cache directories and bash history to clean up the system
    if [ -n "$TARGET_DIR" ]; then
        find "$TARGET_DIR" -type d -name '__pycache__' -delete 2>/dev/null || true
        rm -f "$TARGET_DIR/root/.bash_history"
    fi

    _umount "$TARGET_DIR"
    
    log "SUCCESS" "Home Edition configuration completed!"
}