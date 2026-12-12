#!/bin/bash
# Configure the Security Edition by copying the base Home Edition and adding security-specific tools

source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh

function configure_security {
    source ./scripts/include/build_vars.sh "$@"
    local HOME_DIR="${WORKDIR}/home-$ARCH-$VARIANT"
    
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

    log "INFO" "Installing security tools and menu preset..."
    local retries=5 attempt=1 success=false
    while [ $attempt -le $retries ]; do
        if chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get update && \
            apt-get -y --install-recommends install parrot-tools-full parrot-menu-security"; then
            success=true
            break
        else
            log "WARNING" "Security tools and menu preset installation failed (attempt ${attempt}/${retries})"
            if [ $attempt -lt $retries ]; then
                log "INFO" "Retrying in 10 seconds..."
                sleep 10
            fi
            attempt=$((attempt + 1))
        fi
    done
    if [ "$success" = false ]; then
        error_exit "Security tools and menu preset installation failed after ${retries} attempts"
    fi
    
    # mingw cross-compiler is only available on amd64
    if [ "$ARCH" == "amd64" ]; then
        log "INFO" "Installing mingw cross-compiler..."
        local MINGW_PKGS=(
            gcc-mingw-w64-x86-64-posix
            g++-mingw-w64-x86-64-posix
        )
        chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y install ${MINGW_PKGS[*]}" \
            || log "WARNING" "Error installing mingw cross-compiler"
    fi
    
    # Load list of packages to remove for Security Edition
    if [[ -f "./settings/packages/security.sh" ]]; then
        source ./settings/packages/security.sh
    else
        error_exit "Packages './settings/packages/security.sh' not found"
    fi
    
    log "INFO" "Removing unwanted packages..."
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y remove --purge ${IGNORE_PACKAGES[*]}" \
        || log "WARNING" "Could not remove some unwanted packages"
    
    log "INFO" "Configuring the login manager..."
    local GREETER_SRC="/etc/lightdm/slick-greeter-security.conf"
    local GREETER_DST="/etc/lightdm/slick-greeter.conf"
    chroot "$TARGET_DIR" bash -c "cp $GREETER_SRC $GREETER_DST || true"
    
    log "INFO" "Cleaning up the system..."
    chroot_with_apt_mirror "$TARGET_DIR" bash -c "DEBIAN_FRONTEND=noninteractive apt-get -y autoremove --purge && apt-get clean" || \
        log "WARNING" "Error during system cleanup"

    log "INFO" "Validating required security packages..."
    local package
    local status_format
    status_format="\${db:Status-Status}\n"
    for package in "${SECURITY_REQUIRED_PACKAGES[@]}"; do
        chroot "$TARGET_DIR" dpkg-query -W -f="$status_format" "$package" \
            | grep -qx installed \
            || error_exit "Required security package is not installed: $package"
    done

    log "INFO" "Updating security menu launchers..."
    chroot "$TARGET_DIR" /usr/share/parrot-menu/update-launchers \
        || error_exit "Unable to update security menu launchers"
    
    # The following lines are commented out by default to disable Flatpak Postman installation.
    # They can be uncommented if Flatpak application installation is desired.
    #log "INFO" "Installing Flatpak applications..."
    #chroot "$TARGET_DIR" bash -c "flatpak -y install flathub com.getpostman.Postman" || \
    #    log "WARNING" "Error during the installation of Flatpak applications"
    
    log "INFO" "Disabling unnecessary services..."
    for service in postgres gsad redis-server xrdp opensnitch ssh dnsmasq; do
        chroot "$TARGET_DIR" systemctl disable "$service" || true
    done
    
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