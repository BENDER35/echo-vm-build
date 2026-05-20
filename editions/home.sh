#!/bin/bash

source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh

function configure_home {
    source ./scripts/include/build_vars.sh "$@"
    
    log "INFO" "Configuring Home Edition for ${ARCH} (${VARIANT})..."
    
    _mount "$TARGET_DIR"
    
    log "INFO" "Modernizing APT sources (deb822 format)..."
    chroot "$TARGET_DIR" bash -c "yes | apt modernize-sources" || \
        log "WARNING" "Could not update APT sources with the new format"
    
    log "INFO" "Installing X11 packages..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt update && apt -y install xserver-xorg-input-all xserver-xorg-video-all" || \
        error_exit "Unable to install X11 packages"
    
    log "INFO" "Installing the kernel and GRUB..."
    local GRUB_PKG="grub-efi-$ARCH"
    if [[ "$BOOT_MODE" == "bios" && "$ARCH" == "amd64" ]]; then
        GRUB_PKG="grub-pc"
    fi
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y install linux-image-$ARCH linux-headers-$ARCH $GRUB_PKG" || \
        error_exit "Error during the kernel installation"
    
    log "INFO" "Installing system packages..."
    chroot "$TARGET_DIR" bash -c "echo | DEBIAN_FRONTEND=noninteractive apt -y install locales locales-all plymouth plymouth-themes tasksel cryptsetup cryptsetup-nuke-password iw lvm2 mdadm parted gpart bash-completion rng-tools5 haveged" || \
        error_exit "Error during the installation of system packages"
    
    log "INFO" "Installing system utilities..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y install neovim inxi neofetch htop nload iftop jfsutils hfsplus hfsutils btrfs-progs e2fsprogs dosfstools mtools reiser4progs reiserfsprogs xfsprogs xfsdump ntfs-3g libfsapfs1 libfsapfs-utils apparmor apparmor-profiles apparmor-profiles-extra apparmor-utils apparmor-easyprof apparmor-notify" || \
        log "WARNING" "Error during the installation of system utilities"
    
    # Install drivers and tools optimized for virtualized environments
    log "INFO" "Installing drivers for virtualized environments..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y install qemu-guest-agent spice-vdagent open-vm-tools-desktop" || \
        log "WARNING" "Error during the installation of virtualization drivers"
    


    INSTALL_PACKAGES=(
        "parrot-meta-privacy"
        "parrot-meta-devel"
        "parrot-meta-crypto"
        "parrot-interface"
        "parrot-interface-home"
        "parrot-desktop-${VARIANT}"
        "codium"
        "golang-go"
        "nodejs"
        "npm"
        "default-jdk"
        "python3-pip"
        "git"
        "podman"
        "podman-docker"
        "flatpak"
        "flatpak-xdg-utils"
        "firefox-esr"
    )

    IGNORE_PACKAGES=(
        "akregator-"
        "konqueror-"
        "kmail-"
        "korganizer-"
        "kross-"
        "kup-backup-"
        "kaddressbook-"
        "kdeconnect-"
        "dragonplayer-"
        "juk-"
        "mpv-"
        "mate-user-guide-"
        "pocketsphinx-en-us-"
        "libreoffice-help-en-us-"
        "mythes-en-us-"
        "libreoffice-help-common-"
        "espeak-ng-data-"
        "android-sdk-"
        "dradis-"
        "exploitdb-"
        "ferret-"
        "freepats-"
        "gcc-avr-"
        "gnuradio*-"
        "guile-2.2-libs-"
        "gvim-"
        "imagemagick*-"
        "lmodern-"
        "minicom-"
        "pandoc*-"
        "plasma-discover-"
        "plasma-discover-common-"
        "qttools5-dev-tools-"
        # "qml6-module-org-kde-connect-"
        "libwine-"
        "sqldict-"
        "azure-cli-"
        "awscli-"
        "seclists-"
        "tex-*-"
        "tex-gyre-"
        "thunderbird-"
        "chromium-"
        "chromium-common-"
        "vim-"
        "wine-"
        "wine64-"
        "xpdf-"
        "xpra-"
        "termit-"
        "python3-azure-"
        "mingw-w64-"
    )

    ALL_PACKAGES="${INSTALL_PACKAGES[*]} ${IGNORE_PACKAGES[*]}"
    
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y install ${ALL_PACKAGES}" \
        || error_exit "Unable to install the Desktop Environment: parrot-desktop-${VARIANT}"

    log "INFO" "Removing unwanted packages..."
    # Strip trailing hyphens for the remove command
    REMOVE_LIST=()
    for pkg in "${IGNORE_PACKAGES[@]}"; do
        REMOVE_LIST+=("${pkg%-}")
    done
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y remove --purge ${REMOVE_LIST[*]}" \
        || log "WARNING" "Can't remove unwanted packages"
    
    log "INFO" "Updating menu launchers..."
    chroot "$TARGET_DIR" bash -c "/usr/share/parrot-menu/update-launchers" || \
        log "WARNING" "Error updating menu launchers"
    
    log "INFO" "Configuring lightdm..."
    chroot "$TARGET_DIR" bash -c "cp /etc/lightdm/slick-greeter-$EDITION.conf /etc/lightdm/slick-greeter.conf || true"
    
    log "INFO" "Final package upgrade..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt update && apt -y full-upgrade" || \
        log "WARNING" "Can't perform the packages update"
    
    # IMPORTANT: Clean up the system by removing unnecessary packages and cleaning the cache
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y autoremove --purge && apt clean" || \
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
    chroot "$TARGET_DIR" bash -c "useradd -m -s /bin/bash -p \"\$(openssl passwd parrot)\" user" || \
        error_exit "Could not create 'user'"
    
    echo -e "Username: user\nPassword: parrot\n\nChange password using the passwd command" > "$TARGET_DIR/home/user/Desktop/password.txt"
    
    echo -e "# Host addresses\n127.0.0.1  localhost\n127.0.1.1  parrot\n::1        localhost ip6-localhost ip6-loopback\nff02::1    ip6-allnodes\nff02::2    ip6-allrouters\n# Others" > "$TARGET_DIR/etc/hosts"
    
    echo -e "parrot" > "$TARGET_DIR/etc/hostname"
    
    # Add the user to various system groups for necessary permissions
    log "INFO" "Adding user to appropriate groups..."
    for group in dialout cdrom floppy sudo audio dip video plugdev netdev bluetooth lpadmin scanner docker; do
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
    chroot "$TARGET_DIR" bash -c "echo \"user ALL=(ALL) NOPASSWD: ALL\" > /etc/sudoers.d/20-parrot-virtual"
    
    # Remove Python cache directories and bash history to clean up the system
    if [ -n "$TARGET_DIR" ]; then
        find "$TARGET_DIR" -type d -name '__pycache__' -delete 2>/dev/null || true
        rm -f "$TARGET_DIR/root/.bash_history"
    fi

    _umount "$TARGET_DIR"
    
    log "SUCCESS" "Home Edition configuration completed!"
}