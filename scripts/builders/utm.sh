#!/bin/bash
# shellcheck disable=SC2154,SC2155,SC2034

UTM_BUILDER_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" \
    || error_exit "Unable to locate UTM builder directory"
# shellcheck source=scripts/builders/utm/config.sh
source "$UTM_BUILDER_DIR/utm/config.sh" \
    || error_exit "Unable to load UTM configuration helper"

function build_utm {
	log "INFO" "Creating UTM package..."

    local UTM_ICON="$UTM_BUILDER_DIR/../../assets/utm/Parrot.png"
    [ -f "$UTM_ICON" ] || error_exit "UTM icon not found: $UTM_ICON"

    if [ ! -f "$OUTPUT_FILE.qcow2" ] \
        || [ "$(stat -c%s "$OUTPUT_FILE.qcow2" 2>/dev/null || echo 0)" -lt 1000000 ]; then
        log "WARNING" "qcow2 file not found or invalid. Creating qcow2 image first..."
        ( create_image "$ARCH" "$EDITION" "$VARIANT" "$VERSION" "qcow2" "$SIZE" "$BOOT_MODE" )
    fi
    
    UTM_DIR="$OUTPUT_FILE.utm"
    mkdir -p "$UTM_DIR/Data" \
        || error_exit "Unable to create UTM data directory"

    cp "$UTM_ICON" "$UTM_DIR/Data/Parrot.png" \
        || error_exit "Unable to copy Parrot icon to UTM package"
    
    local QCOW2_DEST="Parrot-${EDITION}-${VERSION}_${ARCH}.qcow2"
    cp "$OUTPUT_FILE.qcow2" "$UTM_DIR/Data/$QCOW2_DEST" \
        || error_exit "Unable to copy qcow2 image to UTM package"
        
    # EFI vars file is only needed for UEFI boot mode.
    # QEMU requires a file of at least _64MB_ to handle UEFI variables correctly.
    if [ "$BOOT_MODE" = "uefi" ]; then
        dd if=/dev/zero of="$UTM_DIR/Data/efi_vars.fd" bs=1M count=64 || \
            error_exit "Unable to create EFI vars file"
        chmod 644 "$UTM_DIR/Data/efi_vars.fd"
    fi

    log "INFO" "Creating UTM configuration..."
    VM_UUID=$(uuidgen)
    DISK_UUID=$(uuidgen)

    generate_mac_address() {
        printf '52:54:00:%02X:%02X:%02X\n' \
            $((RANDOM % 256)) $((RANDOM % 256)) $((RANDOM % 256))
    }
    MAC_ADDRESS=$(generate_mac_address)
    
    CPU_COUNT=4
    MEMORY_SIZE=4096
    
    if [ "$EDITION" = "security" ]; then
        CPU_COUNT=8
        MEMORY_SIZE=8192
    elif [ "$EDITION" = "home" ]; then
        CPU_COUNT=4
        MEMORY_SIZE=4096
    else
        CPU_COUNT=2
        MEMORY_SIZE=2048
    fi
    
    # Resolve architecture-dependent settings for UTM/QEMU
    local QEMU_ARCH QEMU_TARGET QEMU_DISPLAY
    if [ "$ARCH" = "arm64" ]; then
        QEMU_ARCH="aarch64"
        QEMU_TARGET="virt"
        QEMU_DISPLAY="virtio-ramfb-gl"
    else
        QEMU_ARCH="x86_64"
        QEMU_TARGET="q35"
        QEMU_DISPLAY="virtio-vga-gl"
    fi

    # Resolve boot mode setting
    local UEFI_BOOT_VALUE
    if [ "$BOOT_MODE" = "uefi" ]; then
        UEFI_BOOT_VALUE="<true/>"
    else
        UEFI_BOOT_VALUE="<false/>"
    fi
    
    write_utm_config "$UTM_DIR/config.plist" \
        || error_exit "Unable to create UTM configuration"
                        
    log "INFO" "Creating UTM archive..."
    tar -czf "$OUTPUT_FILE.utm.tar.gz" \
        -C "$(dirname "$UTM_DIR")" "$(basename "$UTM_DIR")" \
        || error_exit "Unable to create UTM archive"

    log "INFO" "Moving final UTM package to output directory..."
    cp "$OUTPUT_FILE.utm.tar.gz" "$OUTPUT_DIR/" \
        || error_exit "Failed to copy UTM package to output volume"
        
    log "SUCCESS" "UTM package created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.utm.tar.gz")"
}
