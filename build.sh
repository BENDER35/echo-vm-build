#!/bin/bash
# Official VM Builder
# This script is designed to build virtual machine images for ParrotOS.
# It includes customizable parameters for version, codename, editions, architectures, image formats, size, and compression.

# Default values for the script
source ./settings/config.sh

# Utility functions
source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh
source ./scripts/check_command.sh
source ./scripts/compress.sh
source ./scripts/check_dependencies.sh

# Configure Home and Security Editions
source ./editions/home.sh
source ./editions/security.sh

function show_usage {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -h, --help                Show this help message"
    echo "  -v, --version VERSION     Specify the version (default: $VERSION)"
    echo "  -c, --codename CODENAME   Specify the codename (default: $CODENAME)"
    echo "  -e, --editions EDITIONS   Specify the editions to create (default: ${DEFAULT_EDITIONS[*]})"
    echo "                            Possible values: home, security"
    echo "  -d, --variant VARIANT     Specify the desktop enviroment (default: ${DEFAULT_VARIANTS[*]})"
    echo "                            Possible values: xfce, mate, gnome, kde"                     
    echo "  -a, --archs ARCHS         Specify the architectures to create (default: ${DEFAULT_ARCHS[*]})"
    echo "                            Possible values: amd64, arm64"
    echo "  -f, --formats FORMATS     Specify the image formats to create (default: ${DEFAULT_IMAGE_FORMATS[*]})"
    echo "                            Available values: ${IMAGE_FORMATS[*]}"
    echo "                            Note: 'utm' format is specifically for UTM on macOS"
    echo "  -s, --size SIZE           Specify the image size (default: $DEFAULT_IMAGE_SIZE)"
    echo "  -o, --output DIR          Specify the output directory (default: $OUTPUT_DIR)"
    echo "  -n, --no-compress         Do not compress the final images"
    echo ""
    echo "Examples:"
    echo "  $0 --version 6.3 --editions home --variant gnome --archs amd64 --formats qcow2,vmdk"
    echo "  $0 -v 6.3 -e security -a arm64 -f ova -s 32G -d kde"
    echo ""
    exit 0
}

function create_image {
    local ARCH=$1
    local EDITION=$2
    local VERSION=$3
    local FORMAT=$4
    local SIZE=$5
    local VARIANT=$6
    local TARGET_DIR="${EDITION}-${ARCH}-${VARIANT}"
    local OUTPUT_FILE="$OUTPUT_DIR/Parrot-$EDITION-${VARIANT}-${VERSION}_$ARCH"
    local TEMP=$(mktemp -d)
    
    log "INFO" "Creating $FORMAT image for ${EDITION}-${ARCH}-${VARIANT}..."
    log "INFO" "Directory: $TARGET_DIR"
    
    if [ ! -d "$TARGET_DIR" ]; then
        error_exit "Directory $TARGET_DIR not found"
    fi
    
    mkdir -p "$OUTPUT_DIR"
    
    case $FORMAT in
        "qcow2")
            log "INFO" "Creating QEMU qcow2 image..."
            qemu-img create -f qcow2 "$OUTPUT_FILE.qcow2" "$SIZE" || \
                error_exit "Unable to create qcow2 image"

            log "INFO" "Converting qcow2 image to raw format..."
            qemu-img convert -O raw "$OUTPUT_FILE.qcow2" "$OUTPUT_FILE.raw" || \
                error_exit "Conversion to raw failed"

            if [ ! -f "$OUTPUT_FILE.raw" ]; then
                error_exit "Raw file was not created: $OUTPUT_FILE.raw"
            fi
            chmod 644 "$OUTPUT_FILE.raw"

            log "INFO" "Attaching raw image to loop device..."
            LOOPDEV=$(losetup --show --find --partscan "$OUTPUT_FILE.raw") || {
                log "ERROR" "Failed to attach loop device. Checking loop module status..."
                lsmod | grep loop || log "WARNING" "Loop module not loaded"
                error_exit "Unable to attach raw image"
            }
            sleep 1

            log "INFO" "Creating partitions..."
            echo -e "g\nn\n1\n\n+512M\nt\n1\nn\n2\n\n\np\nw" | fdisk "$LOOPDEV" || \
                error_exit "Unable to create partitions"
            lsblk "$LOOPDEV" || true
            partprobe "$LOOPDEV" || error_exit "Unable to re-read partition table"
            sleep 1

            log "INFO" "Mapping partitions with kpartx..."
            kpartx -av "$LOOPDEV" || error_exit "kpartx failed"
            sleep 2

            LOOPBASENAME=$(basename "$LOOPDEV")
            PART1="/dev/mapper/${LOOPBASENAME}p1"
            PART2="/dev/mapper/${LOOPBASENAME}p2"

            log "INFO" "Creating filesystems..."
            mkfs.fat -F 32 "$PART1" || error_exit "Unable to create FAT32 filesystem"
            mkfs.btrfs -f "$PART2" || error_exit "Unable to create Btrfs filesystem"

            log "INFO" "Creating btrfs subvolumes..."
            mount "$PART2" "$TEMP" || error_exit "Unable to mount $PART2"
            btrfs subvol create "$TEMP/@" || error_exit "Unable to create subvolume @"
            btrfs subvol create "$TEMP/@home" || error_exit "Unable to create subvolume @home"
            umount "$TEMP"
            sleep 2

            log "INFO" "Mounting btrfs subvolumes..."
            mount -o subvol=@,autodefrag,compress=zstd:15 "$PART2" "$TEMP" || \
                error_exit "Unable to mount subvolume @"
            mkdir -p "$TEMP/home"
            mount -o subvol=@home,autodefrag,compress=zstd:15 "$PART2" "$TEMP/home" || \
                error_exit "Unable to mount subvolume @home"
            mkdir -p "$TEMP/boot/efi"
            mount "$PART1" "$TEMP/boot/efi" || error_exit "Unable to mount EFI partition"
            sleep 2

            log "INFO" "Copying files to the system..."
            rsync -Pahq --exclude=dev --exclude=proc --exclude=sys --exclude=run "$TARGET_DIR/" "$TEMP/" || \
                error_exit "Unable to copy files to the system"

            _mount "$TEMP"

            log "INFO" "Creating /etc/fstab..."
            echo "$(blkid | grep $(basename "$PART1") | cut -d' ' -f2) /boot/efi vfat defaults 0 2" > "$TEMP/etc/fstab"
            echo "$(blkid | grep $(basename "$PART2") | cut -d' ' -f2) / btrfs subvol=@,autodefrag,compress=zstd:10 0 1" >> "$TEMP/etc/fstab"
            echo "$(blkid | grep $(basename "$PART2") | cut -d' ' -f2) /home btrfs subvol=@home,autodefrag 0 2" >> "$TEMP/etc/fstab"

            log "INFO" "Installing GRUB..."
            chroot "$TEMP" bash -c "grub-install"
            chroot "$TEMP" bash -c "grub-install --removable" || error_exit "Unable to install GRUB"
            chroot "$TEMP" bash -c "update-initramfs -u" || log "WARNING" "Error updating initramfs"
            chroot "$TEMP" bash -c "update-grub" || log "WARNING" "Error updating GRUB"

            _umount "$TEMP"

            umount "$TEMP/boot/efi" || log "WARNING" "Error unmounting /boot/efi"
            umount "$TEMP/home" || log "WARNING" "Error unmounting /home"
            umount "$TEMP" || log "WARNING" "Error unmounting $TEMP"
            sleep 2

            log "INFO" "Removing partition mappings..."
            kpartx -d "$LOOPDEV" || log "WARNING" "Error removing kpartx mappings"
            sleep 2
            log "INFO" "Detaching loop device..."
            losetup -d "$LOOPDEV" || log "WARNING" "Error detaching loop device"
            sleep 2

            log "INFO" "Converting raw image back to qcow2 format..."
            qemu-img convert -O qcow2 "$OUTPUT_FILE.raw" "$OUTPUT_FILE.qcow2" || \
                error_exit "Unable to convert raw back to qcow2"

            rm -f "$OUTPUT_FILE.raw"

            log "SUCCESS" "qcow2 image created successfully: $OUTPUT_FILE.qcow2"
            ;;
            
        "vmdk"|"vdi")
            if [ ! -f "$OUTPUT_FILE.qcow2" ]; then
                log "WARNING" "qcow2 file not found. Creating qcow2 image first..."
                create_image "$ARCH" "$EDITION" "$VERSION" "qcow2" "$SIZE" "$VARIANT"
            fi

            log "INFO" "Converting image from qcow2 to $FORMAT..."
            qemu-img convert -f qcow2 -O "$FORMAT" "$OUTPUT_FILE.qcow2" "$OUTPUT_FILE.$FORMAT" || \
                error_exit "Unable to convert image from qcow2 to $FORMAT"

            log "SUCCESS" "$FORMAT image created successfully: $OUTPUT_FILE.$FORMAT"
            ;;
            
        "ova")
            # Create the vmdk image if it does not exist already.
            if [ ! -f "$OUTPUT_FILE.vmdk" ]; then
                log "WARNING" "vmdk file not found. Creating vmdk image first..."
                create_image "$ARCH" "$EDITION" "$VERSION" "vmdk" "$SIZE" "$VARIANT"
            fi
            
            log "INFO" "Creating OVA image..."
            
            # Ensure that VBoxManage (VirtualBox) is installed as it is required for OVA export
            check_command "VBoxManage"
            
            VM_NAME="Parrot-$EDITION-${VARIANT}-${VERSION}_$ARCH"
            
            # Unregister and delete the temporary VM if it already exists
            VBoxManage unregistervm "$VM_NAME" --delete >/dev/null 2>&1 || true
            
            log "INFO" "Creating temporary virtual machine..."
            VBoxManage createvm --name "$VM_NAME" --ostype "Debian_64" --register || \
                error_exit "Unable to create the virtual machine"
            
            if [ "$EDITION" = "home" ]; then
                VM_MEMORY=4096
                VM_CPUS=2
            else
                VM_MEMORY=4096
                VM_CPUS=4
            fi
            # Configure the virtual machine with necessary settings, do not forget to add the EFI firmware
            VBoxManage modifyvm "$VM_NAME" --memory "$VM_MEMORY" --cpus "$VM_CPUS" --firmware efi --acpi on --boot1 disk || \
                error_exit "Unable to configure the virtual machine"

            # Enable graphics settings: VMSVGA with 128 MB of VRAM and 3D acceleration
            VBoxManage modifyvm "$VM_NAME" --graphicscontroller vmsvga --vram 128 --accelerate3d on || \
                error_exit "Unable to adjust graphics settings"

            VBoxManage modifyvm "$VM_NAME" --draganddrop bidirectional || \
                error_exit "Unable to enable drag and drop feature"
            
            VBoxManage storagectl "$VM_NAME" --name "SATA Controller" --add sata --controller IntelAHCI || \
                error_exit "Unable to create SATA controller"

            VBoxManage modifyvm "$VM_NAME" --clipboard bidirectional || \
                log "WARNING" "Unable to enable clipboard sharing"
            
            VBoxManage storageattach "$VM_NAME" --storagectl "SATA Controller" --port 0 --device 0 --type hdd --medium "$OUTPUT_FILE.vmdk" || \
                error_exit "Unable to attach the disk"
            
            log "INFO" "Exporting virtual machine as OVA..."
            EDITION_TITLE="$(tr '[:lower:]' '[:upper:]' <<< ${EDITION:0:1})${EDITION:1}"
            VARIANT_UPPER="$(echo "$VARIANT" | tr '[:lower:]' '[:upper:]')"
            CLEAN_VM_NAME="Parrot OS ${VERSION} ${VARIANT_UPPER} ${EDITION_TITLE} Edition"
            
            VBoxManage export "$VM_NAME" --output "$OUTPUT_FILE.ova" --vsys 0 --vmname "$CLEAN_VM_NAME" || \
                error_exit "Unable to export the virtual machine as OVA"
            
            VBoxManage unregistervm "$VM_NAME" --delete || log "WARNING" "Unable to remove temporary virtual machine"
            
            log "SUCCESS" "OVA image created successfully: $OUTPUT_FILE.ova"
            ;;
            
        "utm")

            if [ ! -f "$OUTPUT_FILE.qcow2" ]; then
                log "WARNING" "qcow2 file not found. Creating qcow2 image first..."
                create_image "$ARCH" "$EDITION" "$VERSION" "qcow2" "$SIZE" "$VARIANT"
            fi
            
            log "INFO" "Creating UTM package..."
            
            UTM_DIR="$OUTPUT_FILE.utm"
            mkdir -p "$UTM_DIR"

            mkdir -p "$UTM_DIR/Data"
            
            cp "$OUTPUT_FILE.qcow2" "$UTM_DIR/Data/Parrot-$EDITION-arm64.qcow2" || \
                error_exit "Unable to copy qcow2 image to UTM package"
                
            # This creates an empty 64MB EFI vars file to use as NVRAM for QEMU.
            # QEMU requires a file of at least _64MB_ to handle UEFI variables correctly.
            dd if=/dev/zero of="$UTM_DIR/Data/efi_vars.fd" bs=1M count=64 || \
                error_exit "Unable to create EFI vars file"

            chmod 644 "$UTM_DIR/Data/efi_vars.fd"

            log "INFO" "Creating UTM configuration..."
            VM_UUID=$(uuidgen)
            DISK_UUID=$(uuidgen)

            generate_mac_address() {
                printf '52:54:00:%02X:%02X:%02X\n' $((RANDOM % 256)) $((RANDOM % 256)) $((RANDOM % 256))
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
			<string>virtio-ramfb-gl</string>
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
			<string>Parrot-$EDITION-$VERSION_$ARCH.qcow2</string>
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
		<string>ParrotOS $VERSION $EDITION Edition</string>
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
		<true/>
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
		<string>aarch64</string>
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
		<string>virt</string>
	</dict>
</dict>
</plist>
EOF
                        
            log "INFO" "Creating UTM archive..."
            tar -czf "$OUTPUT_FILE.utm.tar.gz" -C "$(dirname "$UTM_DIR")" "$(basename "$UTM_DIR")" || \
                error_exit "Unable to create UTM archive"
                
            log "SUCCESS" "UTM package created successfully: $OUTPUT_FILE.utm.tar.gz"
            ;;
            
        *)
            error_exit "Unsupported image format: $FORMAT"
            ;;
    esac
    
    rm -rf "$TEMP"
}

function main {
    # Root privileges are required for operations like mounting filesystems and using chroot
    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run as root"
    fi
    
    EDITIONS=("${DEFAULT_EDITIONS[@]}")
    VARIANTS=("${DEFAULT_VARIANTS[@]}")
    ARCHS=("${DEFAULT_ARCHS[@]}")
    FORMATS=("${DEFAULT_IMAGE_FORMATS[@]}")
    IMAGE_SIZE="$DEFAULT_IMAGE_SIZE"
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_usage
                ;;
            -v|--version)
                VERSION="$2"
                shift 2
                ;;
            -c|--codename)
                CODENAME="$2"
                shift 2
                ;;
            # Split comma-separated editions into an array.    
            -e|--editions)
                IFS=',' read -ra EDITIONS <<< "$2"
                shift 2
                ;;
            -d|--variant)
                IFS=',' read -ra VARIANTS <<< "$2"
                shift 2
                ;;
            -a|--archs)
                IFS=',' read -ra ARCHS <<< "$2"
                shift 2
                ;;
            -f|--formats)
                IFS=',' read -ra FORMATS <<< "$2"
                shift 2
                ;;
            -s|--size)
                IMAGE_SIZE="$2"
                shift 2
                ;;
            -o|--output)
                OUTPUT_DIR="$2"
                shift 2
                ;;
            -n|--no-compress)
                COMPRESS=false
                shift
                ;;
            *)
                error_exit "Unrecognized option: $1"
                ;;
        esac
    done
    
    for EDITION in "${EDITIONS[@]}"; do
        if [[ ! " ${DEFAULT_EDITIONS[*]} " =~ " ${EDITION} " ]]; then
            error_exit "Invalid edition: $EDITION"
        fi
    done

    for VARIANT in "${VARIANTS[@]}"; do
        if [[ ! " ${DEFAULT_VARIANTS[*]} " =~ " ${VARIANT} " ]]; then
            error_exit "Invalid desktop enviroment: $VARIANT"
        fi
    done
    
    for ARCH in "${ARCHS[@]}"; do
        if [[ ! " ${DEFAULT_ARCHS[*]} " =~ " ${ARCH} " ]]; then
            error_exit "Invalid architecture: $ARCH"
        fi
    done
    
    for FORMAT in "${FORMATS[@]}"; do
        if [[ ! " ${IMAGE_FORMATS[*]} " =~ " ${FORMAT} " ]]; then
            error_exit "Invalid image format: $FORMAT"
        fi
    done
    
    check_dependencies
    
    mkdir -p "$OUTPUT_DIR"
    
    for VARIANT in "${VARIANTS[@]}"; do
        for ARCH in "${ARCHS[@]}"; do
            for EDITION in "${EDITIONS[@]}"; do
                log "INFO" "Starting build for $EDITION-$ARCH ($VARIANT)"
                
                case $EDITION in
                    "home")
                        bootstrap "$ARCH" "$EDITION" "$CODENAME" "$VARIANT"
                        configure_home "$ARCH" "$EDITION" "$VARIANT"
                        ;;
                    "security")
                        # If the Home Edition for this variant doesn't exist, create it first
                        if [ ! -d "home-$ARCH-$VARIANT" ]; then
                            bootstrap "$ARCH" "home" "$CODENAME" "$VARIANT"
                            configure_home "$ARCH" "home" "$VARIANT"
                        fi
                        bootstrap "$ARCH" "$EDITION" "$CODENAME" "$VARIANT"
                        configure_security "$ARCH" "$EDITION" "$VARIANT"
                        ;;
                    *)
                        error_exit "Unsupported edition: $EDITION"
                        ;;
                esac

                for FORMAT in "${FORMATS[@]}"; do
                    create_image "$ARCH" "$EDITION" "$VERSION" "$FORMAT" "$IMAGE_SIZE" "$VARIANT"
                done

                if [ "$COMPRESS" = true ]; then
                    compress_images "$ARCH" "$EDITION" "$VERSION" "$VARIANT"
                fi

                log "SUCCESS" "Build for $EDITION-$ARCH ($VARIANT) completed!"
            done
        done
    done
    
    log "SUCCESS" "All images have been built successfully!"
}

main "$@"