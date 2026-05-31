#!/bin/bash
# shellcheck disable=SC2154,SC2155,SC2034

function build_ova {
    log "INFO" "Creating OVA image..."
    
    # Create the vmdk image if it does not exist already.
    if [ ! -f "$OUTPUT_FILE.vmdk" ] \
        || [ "$(stat -c%s "$OUTPUT_FILE.vmdk" 2>/dev/null || echo 0)" -lt 1000000 ]; then
        log "WARNING" "vmdk file not found or invalid. Creating vmdk image first..."
        ( create_image "$ARCH" "$EDITION" "$VARIANT" "$VERSION" "vmdk" "$SIZE" "$BOOT_MODE" )
    fi
    
    # Ensure that VBoxManage (VirtualBox) is installed as it is required for OVA export
    check_command "VBoxManage"
    
    VM_NAME="$BASE_NAME"
    
    # Unregister and delete the temporary VM if it already exists
    VBoxManage unregistervm "$VM_NAME" --delete >/dev/null 2>&1 || true
    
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
        --vram 128 --accelerate3d on \
        || error_exit "Unable to adjust graphics settings"

    # It is necessary to install the Guest Additions pack to enable auto‑resize
    #
    # echo "$(VBoxManage list systemproperties | grep 'Default machine folder' | awk -F': ' '{print $2}')/VBoxGuestAdditions.iso"
    VBoxManage setextradata "$VM_NAME" \
        VBoxInternal2/EfiGraphicsResolution 1920x1080 \
        || log "WARNING" "Unable to set a default window resolution"

    VBoxManage modifyvm "$VM_NAME" --draganddrop bidirectional \
        || error_exit "Unable to enable drag and drop feature"

    VBoxManage storagectl "$VM_NAME" --name "SATA Controller" \
        --add sata --controller IntelAHCI \
        || error_exit "Unable to create SATA controller"

    VBoxManage modifyvm "$VM_NAME" --clipboard bidirectional \
        || log "WARNING" "Unable to enable clipboard sharing"

    VBoxManage storageattach "$VM_NAME" --storagectl "SATA Controller" \
        --port 0 --device 0 --type hdd --medium "$OUTPUT_FILE.vmdk" \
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
