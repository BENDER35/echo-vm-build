#!/bin/bash
# shellcheck disable=SC2154,SC2155,SC2034

function configure_ova_guest {
    local guest=$1
    local session=""
    local packages=(virtualbox-guest-x11)

    case "$VARIANT" in
        kde)
            packages+=(kwin-x11)
            session=plasmax11
            ;;
        gnome)
            packages+=(gnome-session-xsession)
            session=gnome-xorg
            ;;
    esac

    log "INFO" "Installing VirtualBox Guest Additions in the OVA disk..."
    chroot_with_apt_mirror "$guest" apt-get update \
        || error_exit "Unable to update OVA package lists"
    chroot_with_apt_mirror "$guest" env DEBIAN_FRONTEND=noninteractive apt-get \
        install -y --no-install-recommends "${packages[@]}" \
        || error_exit "Unable to install VirtualBox Guest Additions"
    chroot_with_apt_mirror "$guest" apt-get clean \
        || error_exit "Unable to clean OVA package cache"

    # VirtualBox drag and drop needs an X11 session on Linux guests.
    if [ -n "$session" ]; then
        local lightdm_conf="$guest/etc/lightdm/lightdm.conf.d"
        [ -f "$guest/usr/share/xsessions/$session.desktop" ] \
            || error_exit "OVA X11 session $session is not available"
        mkdir -p "$lightdm_conf"
        printf '[Seat:*]\nautologin-session=%s\n' "$session" \
            > "$lightdm_conf/60-virtualbox-x11.conf"
    fi
}

function build_ova {
    log "INFO" "Creating OVA image..."

    check_command "VBoxManage"

    VM_NAME="$BASE_NAME"

    # Unregister and delete the temporary VM if it already exists
    VBoxManage unregistervm "$VM_NAME" --delete >/dev/null 2>&1 || true

    local ova_disk="${OUTPUT_FILE}-virtualbox.vmdk"
    build_vm_disk vmdk "$ova_disk"

    log "INFO" "Creating temporary virtual machine..."
    VBoxManage createvm --name "$VM_NAME" --ostype "Debian_64" --register \
        || error_exit "Unable to create the virtual machine"
    
    if [ "$EDITION" = "home" ]; then
        VM_MEMORY=4096
        VM_CPUS=2
    else
        VM_MEMORY=4096
        VM_CPUS=4
    fi
    # Configure the virtual machine with necessary settings, do not forget to add the EFI firmware
    local FIRMWARE="efi"
    if [ "$BOOT_MODE" == "bios" ]; then
        FIRMWARE="bios"
    fi

    VBoxManage modifyvm "$VM_NAME" --memory "$VM_MEMORY" --cpus "$VM_CPUS" \
        --firmware "$FIRMWARE" --acpi on --boot1 disk \
        || error_exit "Unable to configure the virtual machine"

    VBoxManage modifyvm "$VM_NAME" --icon-file ./assets/logo.png \
        || log "WARNING" "Unable to add ParrotSec logo"

    VBoxManage modifyvm "$VM_NAME" --graphicscontroller vmsvga \
        --accelerate-3d on --vram 256 \
        || error_exit "Unable to adjust graphics settings"

    VBoxManage setextradata "$VM_NAME" \
        VBoxInternal2/EfiGraphicsResolution 1920x1080 \
        || log "WARNING" "Unable to set a default window resolution"

    VBoxManage modifyvm "$VM_NAME" --clipboard-mode bidirectional \
        --drag-and-drop bidirectional \
        || error_exit "Unable to enable bidirectional VirtualBox sharing"

    VBoxManage storagectl "$VM_NAME" --name "SATA Controller" \
        --add sata --controller IntelAHCI \
        || error_exit "Unable to create SATA controller"

    VBoxManage storageattach "$VM_NAME" --storagectl "SATA Controller" \
        --port 0 --device 0 --type hdd --medium "$ova_disk" \
        || error_exit "Unable to attach the disk"
    
    log "INFO" "Exporting virtual machine as OVA..."
    local EDITION_TITLE
    EDITION_TITLE="$(tr '[:lower:]' '[:upper:]' <<< ${EDITION:0:1})${EDITION:1}"
    local VARIANT_UPPER
    VARIANT_UPPER="$(echo "$VARIANT" | tr '[:lower:]' '[:upper:]')"
    local CLEAN_VM_NAME
    CLEAN_VM_NAME="Parrot OS ${VERSION} ${VARIANT_UPPER} ${EDITION_TITLE} Edition"

    VBoxManage export "$VM_NAME" --output "$OUTPUT_FILE.ova" \
        --vsys 0 --vmname "$CLEAN_VM_NAME" \
        || error_exit "Unable to export the virtual machine as OVA"

    VBoxManage unregistervm "$VM_NAME" --delete \
        || log "WARNING" "Unable to remove temporary virtual machine"
    
    log "INFO" "Moving final OVA to output directory..."
    cp "$OUTPUT_FILE.ova" "$OUTPUT_DIR/" \
        || error_exit "Failed to copy OVA image to output volume"

    log "SUCCESS" "OVA image created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.ova")"
}
