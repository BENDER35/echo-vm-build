#!/bin/bash
# shellcheck disable=SC2154,SC2155,SC2034

function build_utm {
	log "INFO" "Creating UTM package..."
	
    if [ ! -f "$OUTPUT_FILE.qcow2" ] \
        || [ "$(stat -c%s "$OUTPUT_FILE.qcow2" 2>/dev/null || echo 0)" -lt 1000000 ]; then
        log "WARNING" "qcow2 file not found or invalid. Creating qcow2 image first..."
        ( create_image "$ARCH" "$EDITION" "$VARIANT" "$VERSION" "qcow2" "$SIZE" "$BOOT_MODE" )
    fi
    
    UTM_DIR="$OUTPUT_FILE.utm"
    mkdir -p "$UTM_DIR"
    mkdir -p "$UTM_DIR/Data"
    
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
    
    cat > "$UTM_DIR/config.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Backend</key>
	<string>QEMU</string>
	<key>ConfigurationVersion</key>
	<integer>4</integer>
	<key>Display</key>
	<array>
		<dict>
			<key>DownscalingFilter</key>
			<string>Linear</string>
			<key>DynamicResolution</key>
			<true/>
			<key>Hardware</key>
			<string>$QEMU_DISPLAY</string>
			<key>NativeResolution</key>
			<true/>
			<key>UpscalingFilter</key>
			<string>Linear</string>
		</dict>
	</array>
	<key>Drive</key>
	<array>
		<dict>
			<key>Identifier</key>
			<string>$DISK_UUID</string>
			<key>ImageName</key>
			<string>Parrot-${EDITION}-${VERSION}_${ARCH}.qcow2</string>
			<key>ImageType</key>
			<string>Disk</string>
			<key>Interface</key>
			<string>VirtIO</string>
			<key>InterfaceVersion</key>
			<integer>1</integer>
			<key>ReadOnly</key>
			<false/>
		</dict>
	</array>
	<key>Information</key>
	<dict>
		<key>Icon</key>
		<string>linux</string>
		<key>IconCustom</key>
		<false/>
		<key>Name</key>
		<string>ParrotOS ${VERSION} ${EDITION} Edition</string>
		<key>UUID</key>
		<string>$VM_UUID</string>
	</dict>
	<key>Input</key>
	<dict>
		<key>MaximumUsbShare</key>
		<integer>3</integer>
		<key>UsbBusSupport</key>
		<string>3.0</string>
		<key>UsbSharing</key>
		<false/>
	</dict>
	<key>Network</key>
	<array>
		<dict>
			<key>Hardware</key>
			<string>virtio-net-pci</string>
			<key>IsolateFromHost</key>
			<false/>
			<key>MacAddress</key>
			<string>$MAC_ADDRESS</string>
			<key>Mode</key>
			<string>Shared</string>
			<key>PortForward</key>
			<array/>
		</dict>
	</array>
	<key>QEMU</key>
	<dict>
		<key>AdditionalArguments</key>
		<array/>
		<key>BalloonDevice</key>
		<true/>
		<key>DebugLog</key>
		<false/>
		<key>Hypervisor</key>
		<true/>
		<key>PS2Controller</key>
		<false/>
		<key>RNGDevice</key>
		<true/>
		<key>RTCLocalTime</key>
		<false/>
		<key>TPMDevice</key>
		<false/>
		<key>TSO</key>
		<false/>
		<key>UEFIBoot</key>
		$UEFI_BOOT_VALUE
	</dict>
	<key>Serial</key>
	<array/>
	<key>Sharing</key>
	<dict>
		<key>ClipboardSharing</key>
		<true/>
		<key>DirectoryShareMode</key>
		<string>VirtFS</string>
		<key>DirectoryShareReadOnly</key>
		<false/>
	</dict>
	<key>Sound</key>
	<array>
		<dict>
			<key>Hardware</key>
			<string>intel-hda</string>
		</dict>
	</array>
	<key>System</key>
	<dict>
		<key>Architecture</key>
		<string>$QEMU_ARCH</string>
		<key>CPU</key>
		<string>default</string>
		<key>CPUCount</key>
		<integer>$CPU_COUNT</integer>
		<key>CPUFlagsAdd</key>
		<array/>
		<key>CPUFlagsRemove</key>
		<array/>
		<key>ForceMulticore</key>
		<true/>
		<key>JITCacheSize</key>
		<integer>0</integer>
		<key>MemorySize</key>
		<integer>$MEMORY_SIZE</integer>
		<key>Target</key>
		<string>$QEMU_TARGET</string>
	</dict>
</dict>
</plist>
EOF
                        
    log "INFO" "Creating UTM archive..."
    tar -czf "$OUTPUT_FILE.utm.tar.gz" \
        -C "$(dirname "$UTM_DIR")" "$(basename "$UTM_DIR")" \
        || error_exit "Unable to create UTM archive"

    log "INFO" "Moving final UTM package to output directory..."
    cp "$OUTPUT_FILE.utm.tar.gz" "$OUTPUT_DIR/" \
        || error_exit "Failed to copy UTM package to output volume"
        
    log "SUCCESS" "UTM package created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.utm.tar.gz")"
}
