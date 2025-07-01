#!/bin/bash

source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh

function configure_home {
    local ARCH=$1
    local EDITION=$2
    local VARIANT=$3
    local TARGET_DIR="${EDITION}-${ARCH}-${VARIANT}"
    
    log "INFO" "Configuring Home Edition for ${ARCH} (${VARIANT})..."
    
    _mount "$TARGET_DIR"
    
    log "INFO" "Installing X11 packages..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt update && apt -y install xserver-xorg-input-all xserver-xorg-video-all" || \
        log "WARNING" "Error during the installation of X11 packages"
    
    log "INFO" "Installing the kernel and GRUB..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y install linux-image-$ARCH linux-headers-$ARCH grub-efi-$ARCH" || \
        log "WARNING" "Error during the kernel installation"
    
    log "INFO" "Installing system packages..."
    chroot "$TARGET_DIR" bash -c "echo | DEBIAN_FRONTEND=noninteractive apt -y install locales locales-all plymouth plymouth-themes tasksel cryptsetup cryptsetup-nuke-password iw lvm2 mdadm parted gpart bash-completion rng-tools5 haveged" || \
        log "WARNING" "Error during the installation of system packages"
    
    log "INFO" "Installing system utilities..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y install neovim inxi neofetch htop nload iftop jfsutils hfsplus hfsutils btrfs-progs e2fsprogs dosfstools mtools reiser4progs reiserfsprogs xfsprogs xfsdump ntfs-3g libfsapfs1 libfsapfs-utils apparmor apparmor-profiles apparmor-profiles-extra apparmor-utils apparmor-easyprof apparmor-notify" || \
        log "WARNING" "Error during the installation of system utilities"
    
    # Install drivers and tools optimized for virtualized environments
    log "INFO" "Installing drivers for virtualized environments..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y install qemu-guest-agent spice-vdagent open-vm-tools-desktop" || \
        log "WARNING" "Error during the installation of virtualization drivers"
    
    log "INFO" "Installing packages from backports..."
    chroot "$TARGET_DIR" bash -c "apt -y -t lory-backports install parrot-meta-privacy" || \
        log "WARNING" "Error during the installation of backports packages (non-critical)"

    INSTALL_PACKAGES=(
        "parrot-meta-devel"
        "parrot-meta-crypto"
        "parrot-interface"
        "parrot-interface-home"
        "parrot-desktop-${VARIANT}"
        "parrot-meta-devel"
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

    REMOVE_PACKAGES=(
        "chromium-"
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
        "seclists-"
        "tex-*-"
        "tex-gyre-"
        "thunderbird-"
        "vim-"
        "wine-"
        "wine64-"
        "xpdf-"
        "xpra-"
        "termit-"
        "python3-azure-"
        "dotnet-sdk-6-"
        "dotnet-sdk-7-"
        "dotnet-sdk-8-"
        "dotnet-sdk-9-"
        "llvm-15-dev-"
        "llvm-14-dev-"
        "libboost1.74-dev-"
        "awscli-"
        "dotnet-runtime-6.0-"
        "dotnet-runtime-7.0-"
        "dotnet-runtime-8.0-"
        "dotnet-runtime-9.0-"
        "llvm-14-"
        "llvm-15-"
        "dotnet-targeting-pack-9.0-"
        "dotnet-targeting-pack-8.0-"
        "dotnet-targeting-pack-7.0-"
        "dotnet-targeting-pack-6.0-"
        "mingw-w64-"
    )

    ALL_PACKAGES="${INSTALL_PACKAGES[*]} ${REMOVE_PACKAGES[*]}"
    
    log "INFO" "Installing desktop environment and development tools..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y -t lory-backports install $ALL_PACKAGES" || \
        log "WARNING" "Error during the installation of the desktop environment"
    
    # Update the menu launchers to ensure all shortcuts are properly configured
    log "INFO" "Updating menu launchers..."
    chroot "$TARGET_DIR" bash -c "/usr/share/parrot-menu/update-launchers" || \
        log "WARNING" "Error updating menu launchers"
    
    log "INFO" "Configuring lightdm..."
    chroot "$TARGET_DIR" bash -c "cp /etc/lightdm/slick-greeter-$EDITION.conf /etc/lightdm/slick-greeter.conf || true"
    
    log "INFO" "Final package upgrade..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt update && apt -y full-upgrade -t lory-backports" || \
        log "WARNING" "Error during the package update"
    
    # IMPORTANT: Clean up the system by removing unnecessary packages and cleaning the cache
    log "INFO" "Cleaning the system..."
    chroot "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt -y autoremove --purge && apt clean" || \
        log "WARNING" "Error during system cleanup"
   
    log "INFO" "Disabling unnecessary services..."
    chroot "$TARGET_DIR" bash -c "systemctl disable postgres || true; systemctl disable gsad || true; systemctl disable redis-server || true; systemctl disable xrdp || true; systemctl disable opensnitch || true; systemctl disable ssh || true"
    
    log "INFO" "Updating initramfs..."
    chroot "$TARGET_DIR" bash -c "update-initramfs -u" || \
        log "WARNING" "Error updating initramfs"
    
    # Create a new user with a predefined password "parrot"
    log "INFO" "Creating user..."
    chroot "$TARGET_DIR" bash -c "useradd -m -s /bin/bash -p \"\$(openssl passwd parrot)\" user" || \
        log "WARNING" "Error creating user"
    
    echo -e "Username: user\nPassword: parrot\n\nChange password using the passwd command" > "$TARGET_DIR/home/user/Desktop/password.txt"
    
    echo -e "# Host addresses\n127.0.0.1  localhost\n127.0.1.1  parrot\n::1        localhost ip6-localhost ip6-loopback\nff02::1    ip6-allnodes\nff02::2    ip6-allrouters\n# Others" > "$TARGET_DIR/etc/hosts"
    
    echo -e "parrot" > "$TARGET_DIR/etc/hostname"
    
    # Add the user to various system groups for necessary permissions
    log "INFO" "Adding user to appropriate groups..."
    chroot "$TARGET_DIR" bash -c 'for group in dialout cdrom floppy sudo audio dip video plugdev netdev bluetooth lpadmin scanner docker; do adduser user $group || true; done'
    
    log "INFO" "Configuring autologin..."
    chroot "$TARGET_DIR" bash -c "sed -i \"s/#autologin-user=/autologin-user=user/\" /etc/lightdm/lightdm.conf"
    
    log "INFO" "Configuring passwordless sudo..."
    chroot "$TARGET_DIR" bash -c "echo \"user ALL=(ALL) NOPASSWD: ALL\" > /etc/sudoers.d/20-parrot-virtual"
    
    # Remove Python cache directories and bash history to clean up the system
    [ -n "$TARGET_DIR" ] && find "$TARGET_DIR" -type d -name '__pycache__' -delete 2>/dev/null || true
    rm -f "$TARGET_DIR/root/.bash_history" || true
    
    _umount "$TARGET_DIR"
    
    log "SUCCESS" "Home Edition configuration completed!"
}