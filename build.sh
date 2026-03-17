#!/bin/bash
# This VM Builder is designed to build virtual machine images for ParrotOS.

# It includes customizable parameters for version, codename, editions, 
# architectures, image formats, size, and compression.

set -euo pipefail

# Default values for the script.
source ./settings/config.sh

source ./scripts/logging.sh
source ./scripts/exit_handler.sh
source ./scripts/mount_utils.sh
source ./scripts/bootstrap.sh
source ./scripts/check_command.sh
source ./scripts/compress.sh
source ./scripts/check_dependencies.sh

# Set and use Home and Security Editions configurations 
# by installing some related packages.
source ./editions/home.sh
source ./editions/security.sh

# Global variables for the trap cleanup (will be set as needed)
TEMP_GLOBAL=""
LOOPDEV_GLOBAL=""

function cleanup {
    local EXIT_CODE=$?
    if [ $EXIT_CODE -ne 0 ]; then
        log "WARNING" "Script exited with error $EXIT_CODE. Performing emergency cleanup..."
    fi

    if [ -n "$TEMP_GLOBAL" ] && [ -d "$TEMP_GLOBAL" ]; then
        log "INFO" "Cleaning up mount points in $TEMP_GLOBAL..."
        # Try to unmount everything under $TEMP_GLOBAL
        _umount "$TEMP_GLOBAL" || true
        
        # Check for specific partitions that might be mounted separately
        if mountpoint -q "$TEMP_GLOBAL/boot/efi" 2>/dev/null; then umount -l "$TEMP_GLOBAL/boot/efi" || true; fi
        if mountpoint -q "$TEMP_GLOBAL/home" 2>/dev/null; then umount -l "$TEMP_GLOBAL/home" || true; fi
        if mountpoint -q "$TEMP_GLOBAL" 2>/dev/null; then umount -l "$TEMP_GLOBAL" || true; fi
        
        rm -rf "$TEMP_GLOBAL"
        TEMP_GLOBAL=""
    fi

    if [ -n "$LOOPDEV_GLOBAL" ]; then
        log "INFO" "Cleaning up loop device $LOOPDEV_GLOBAL..."
        kpartx -d "$LOOPDEV_GLOBAL" 2>/dev/null || true
        losetup -d "$LOOPDEV_GLOBAL" 2>/dev/null || true
        LOOPDEV_GLOBAL=""
    fi
}

trap cleanup EXIT INT TERM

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
    echo "  -w, --workdir DIR         Specify the working directory for chroots"
    echo "  -n, --no-compress         Do not compress the final images"
    echo ""
    echo "Examples:"
    echo "  $0 --version 7.1 --editions home --variant gnome --archs amd64 --formats qcow2,vmdk"
    echo "  $0 -v 7.1 -e security -a arm64 -f ova -s 32G -d kde"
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
    local WORKDIR="${WORKDIR:-.}"
    local TARGET_DIR="${WORKDIR}/${EDITION}-${ARCH}-${VARIANT}"

    # Determine if we need to include the DE name in the filename.
    # If the user requested only one DE (length of array is 1), we omit it.
    local VARIANT_SUFFIX="-${VARIANT}"
    if [ "${#VARIANTS[@]}" -eq 1 ]; then
        VARIANT_SUFFIX=""
    fi

    # Example: Parrot-Home-KDE-7.1_amd64
    local BASE_NAME="Parrot-$EDITION${VARIANT_SUFFIX}-${VERSION}_$ARCH"
    
    # Use a local directory for building, NOT the mounted volume.
    local LOCAL_BUILD_DIR=".build/workspace"
    mkdir -p "$LOCAL_BUILD_DIR"
    local OUTPUT_FILE="$LOCAL_BUILD_DIR/$BASE_NAME"
    
    TEMP_GLOBAL=$(mktemp -d -p ".build")
    local TEMP="$TEMP_GLOBAL"
    
    log "INFO" "Creating $FORMAT image for ${EDITION}-${ARCH}-${VARIANT}..."
    log "INFO" "Internal Workspace: $LOCAL_BUILD_DIR"
    
    if [ ! -d "$TARGET_DIR" ]; then
        error_exit "Directory $TARGET_DIR not found"
    fi
    
    mkdir -p "$OUTPUT_DIR"
    
    # Almost all virtual images created are using this script originate from a _.qcow2_.
    # This file is then converted to the desired format (vmdk, ova, vdi, utm) once
    # all the necessary changes have been made.
    case $FORMAT in
        "qcow2")
            # The (very) first step would be to create the qcow2 image,
            # with a certain size (32 GB or 64 GB by default).
            log "INFO" "Creating QEMU qcow2 image..."
            qemu-img create -f qcow2 "$OUTPUT_FILE.qcow2" "$SIZE" || \
                error_exit "Unable to create qcow2 image"

            # Currently, the image is empty. 
            # Converting to _raw_ format enables us to manipulate 
            # the image using tools that allow us to partition 
            # and perform many other operations.
            # This would not be possible directly with .qcow2.
            log "INFO" "Converting qcow2 image to raw format..."
            qemu-img convert -O raw "$OUTPUT_FILE.qcow2" "$OUTPUT_FILE.raw" || \
                error_exit "Conversion to raw failed"

            if [ ! -f "$OUTPUT_FILE.raw" ]; then
                error_exit "raw file was not created: $OUTPUT_FILE.raw"
            fi

            # We should make sure we can work on this image.
            chmod 644 "$OUTPUT_FILE.raw"

            log "INFO" "Attaching raw image to loop device..."
            # Assign our .raw to a loop device. 
            # Let's interact with our raw image as if it were a "real" physical disk.
            #
            # --partscan: 
            #   force the kernel to scan the partition table 
            #   of a newly created loop device
            LOOPDEV=$(losetup --show --find --partscan "$OUTPUT_FILE.raw") || {
                LOOPDEV=""
                log "ERROR" "Failed to attach loop device. Checking loop module status..."
                # But is the loop module loaded? 
                # If something goes wrong, we should stop this program 
                lsmod | grep loop || error_exit "Loop module not loaded"
                # ...otherwise we cannot perform any operation on it.
                error_exit "Unable to attach raw image"
            }
            LOOPDEV_GLOBAL="$LOOPDEV"

            # Short pause to allow the system to recognise the loop device.
            sleep 1

            # Let's create two partitions.
            # - 'g': set GUID Partition Table
            # - 'n', '1', '', '+512M': 512 MB.
            # - 't', '1': and set the partition type to EFI.
            # - 'n', '2': the second partition extends to the end of the disk.
            # - 'p', 'w': show the partition table and save changes.
            log "INFO" "Creating partitions..."
            echo -e "g\nn\n1\n\n+512M\nt\n1\nn\n2\n\n\np\nw" | fdisk "$LOOPDEV" || \
                error_exit "Unable to create new partitions"
            # lsblk "$LOOPDEV" || true

            # Force the kernel to re-read the new partition table.
            # These two partitions form the basis of our system; 
            # without them, we would have no way of installing it.
            partprobe "$LOOPDEV" || error_exit "Unable to re-read the partition table"
            sleep 1

            log "INFO" "Mapping partitions with kpartx..."
            # For each partition found (2), create a new device mapper:
            #
            # - /dev/mapper/loopXp1
            # - /dev/mapper/loopXp2
            #
            # These devices allow user tools (like mount, mkfs, rsync, etc...) 
            # to operate on individual partitions as if they were separate disks.
            #
            # -a: generate a new device mapper for every partition found
            # -v: verbose
            kpartx -av "$LOOPDEV" || error_exit "kpartx failed. Cannot create device mapper"
            sleep 2 # Let the system synchronize. 
            # One or two seconds is generally considered acceptable.

            # Keep the base name of the device to obtain the mappers.
            LOOPBASENAME=$(basename "$LOOPDEV")
            log "INFO" "${LOOPBASENAME}p1"
            log "INFO" "${LOOPBASENAME}p2"
            PART1="/dev/mapper/${LOOPBASENAME}p1"
            PART2="/dev/mapper/${LOOPBASENAME}p2"

            log "INFO" "Creating filesystems..."
            mkfs.fat -F 32 "$PART1" || error_exit "Unable to create FAT32 filesystem"
            # COW, snapshots, subvolumes and many other features.
            mkfs.btrfs -f "$PART2" || error_exit "Unable to create Btrfs filesystem"

            log "INFO" "Creating btrfs subvolumes..."
            # Mounting and unmounting let us perform any operation in our filesystem
            # like creating new subvolumes. 
            #
            # We will use mount/unmount for subsequent operations. 
            # But, forgetting to unmount *could* result in data corruption.
            mount "$PART2" "$TEMP" || error_exit "Unable to mount $PART2"
            btrfs subvol create "$TEMP/@" || error_exit "Unable to create subvolume @"
            btrfs subvol create "$TEMP/@home" || error_exit "Unable to create subvolume @home"
            umount "$TEMP" # _unmount_ forces the flush of all I/O buffers
            sleep 2

            # Let's prepare @ and @home to subsequently load our "chroot" into the image.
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
            # Here we are *actually* copying the chroot files ($TARGET_DIR) into the image, 
            # excluding unnecessary pseudo filesystems (dev, proc, sys, run).
            # -PahqXAH: progress, preserve attributes, extended attributes, acl, hard links, reduce output.
            rsync -PahqXAH --numeric-ids --exclude=/dev --exclude=/proc --exclude=/sys --exclude=/run "$TARGET_DIR/" "$TEMP/" || \
                error_exit "Unable to copy files to the system"

            _mount "$TEMP" # Check ./mount_utils.sh

            log "INFO" "Creating /etc/fstab..."
            mkdir -p "$TEMP/etc"
            local UUID_PART1=$(blkid -s UUID -o value "$PART1")
            local UUID_PART2=$(blkid -s UUID -o value "$PART2")
            
            if [ -z "$UUID_PART1" ] || [ -z "$UUID_PART2" ]; then
                error_exit "Failed to retrieve UUIDs for partitions"
            fi

            echo "UUID=$UUID_PART1 /boot/efi vfat defaults 0 2" > "$TEMP/etc/fstab"
            echo "UUID=$UUID_PART2 / btrfs subvol=@,autodefrag,compress=zstd:10 0 1" >> "$TEMP/etc/fstab"
            echo "UUID=$UUID_PART2 /home btrfs subvol=@home,autodefrag 0 2" >> "$TEMP/etc/fstab"

            log "INFO" "Installing GRUB..."

            local GRUB_TARGET=""
            if [ "$ARCH" == "amd64" ]; then
                GRUB_TARGET="x86_64-efi"
            elif [ "$ARCH" == "arm64" ]; then
                GRUB_TARGET="arm64-efi"
            else
                error_exit "Unsupported architecture for GRUB: $ARCH"
            fi

            chroot "$TEMP" bash -c "grub-install --target=$GRUB_TARGET"
            chroot "$TEMP" bash -c "grub-install --target=$GRUB_TARGET --removable" || error_exit "Unable to install GRUB for $ARCH"
            # Always regenerate initramfs and update GRUB config
            chroot "$TEMP" bash -c "update-initramfs -u" || error_exit "Error updating initramfs..."
            chroot "$TEMP" bash -c "update-grub" || error_exit "Error updating GRUB..."

            _umount "$TEMP"
            umount "$TEMP/boot/efi" || true
            umount "$TEMP/home" || true
            umount "$TEMP" || true
            
            sync # Force flush of all writes before detaching
            sleep 2

            log "INFO" "Removing partition mappings..."
            # We do not need kpartx mappings anymore
            kpartx -d "$LOOPDEV" || error_exit "Error removing kpartx mappings"
            sleep 2

            log "INFO" "Detaching loop devices..."
            losetup -d "$LOOPDEV" || error_exit "Error detaching loop device"
            LOOPDEV=""
            LOOPDEV_GLOBAL="" # Clear global after local cleanup
            
            sync
            sleep 2

            # If the script has not terminated early, 
            # this indicates that all the fundamental operations 
            # have been performed successfully.
            #
            # The image contains everything needed for proper functioning.
            #
            # We can therefore now convert our .raw image back to .qcow2.
            log "INFO" "Converting raw image back to qcow2 format..."
            qemu-img convert -O qcow2 "$OUTPUT_FILE.raw" "$OUTPUT_FILE.qcow2" || \
                error_exit "Unable to convert raw back to qcow2"

            # There is no need to keep our raw image.
            rm -f "$OUTPUT_FILE.raw"
            
            log "INFO" "Moving final qcow2 to output directory..."
            cp "$OUTPUT_FILE.qcow2" "$OUTPUT_DIR/" || error_exit "Failed to copy image to output volume"

            log "SUCCESS" "qcow2 image created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.qcow2")"
            ;;
            
        "vmdk"|"vdi")
            if [ ! -f "$OUTPUT_FILE.qcow2" ] || [ "$(stat -c%s "$OUTPUT_FILE.qcow2" 2>/dev/null || echo 0)" -lt 1000000 ]; then
                log "WARNING" "qcow2 file not found or invalid. Creating qcow2 image first..."
                ( create_image "$ARCH" "$EDITION" "$VERSION" "qcow2" "$SIZE" "$VARIANT" )
            fi

            log "INFO" "Converting image from qcow2 to $FORMAT..."
            qemu-img convert -f qcow2 -O "$FORMAT" "$OUTPUT_FILE.qcow2" "$OUTPUT_FILE.$FORMAT" || \
                error_exit "Unable to convert image from qcow2 to $FORMAT"

            log "INFO" "Moving final $FORMAT to output directory..."
            cp "$OUTPUT_FILE.$FORMAT" "$OUTPUT_DIR/" || error_exit "Failed to copy $FORMAT image to output volume"

            log "SUCCESS" "$FORMAT image created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.$FORMAT")"
            ;;
            
        "ova")
            # Create the vmdk image if it does not exist already.
            if [ ! -f "$OUTPUT_FILE.vmdk" ] || [ "$(stat -c%s "$OUTPUT_FILE.vmdk" 2>/dev/null || echo 0)" -lt 1000000 ]; then
                log "WARNING" "vmdk file not found or invalid. Creating vmdk image first..."
                ( create_image "$ARCH" "$EDITION" "$VERSION" "vmdk" "$SIZE" "$VARIANT" )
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

            VBoxManage modifyvm "$VM_NAME" --icon-file ./assets/logo.png || \
                log "WARNING" "Unable to add ParrotSec logo"

            # Enable graphics settings: VMSVGA with 128 MB of VRAM and 3D acceleration
            VBoxManage modifyvm "$VM_NAME" --graphicscontroller vmsvga --vram 128 --accelerate3d on || \
                error_exit "Unable to adjust graphics settings"

            # It is necessary to install the Guest Additions pack to enable auto‑resize
            #
            # echo "$(VBoxManage list systemproperties | grep 'Default machine folder' | awk -F': ' '{print $2}')/VBoxGuestAdditions.iso"
            VBoxManage setextradata "$VM_NAME" VBoxInternal2/EfiGraphicsResolution 1920x1080 || \
                log "WARNING" "Unable to set a default window resolution"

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
            
            log "INFO" "Moving final OVA to output directory..."
            cp "$OUTPUT_FILE.ova" "$OUTPUT_DIR/" || error_exit "Failed to copy OVA image to output volume"

            log "SUCCESS" "OVA image created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.ova")"
            ;;
            
        "utm")

            if [ ! -f "$OUTPUT_FILE.qcow2" ] || [ "$(stat -c%s "$OUTPUT_FILE.qcow2" 2>/dev/null || echo 0)" -lt 1000000 ]; then
                log "WARNING" "qcow2 file not found or invalid. Creating qcow2 image first..."
                ( create_image "$ARCH" "$EDITION" "$VERSION" "qcow2" "$SIZE" "$VARIANT" )
            fi
            
            log "INFO" "Creating UTM package..."
            
            UTM_DIR="$OUTPUT_FILE.utm"
            mkdir -p "$UTM_DIR"
            mkdir -p "$UTM_DIR/Data"
            
            cp "$OUTPUT_FILE.qcow2" "$UTM_DIR/Data/Parrot-${EDITION}-${VERSION}_${ARCH}.qcow2" || \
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
            
            log "INFO" "Moving final UTM package to output directory..."
            cp "$OUTPUT_FILE.utm.tar.gz" "$OUTPUT_DIR/" || error_exit "Failed to copy UTM package to output volume"
                
            log "SUCCESS" "UTM package created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.utm.tar.gz")"
            ;;
            
        *)
            error_exit "Unsupported image format: $FORMAT"
            ;;
    esac
    
    rm -rf "$TEMP"
    TEMP=""
    TEMP_GLOBAL=""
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
    WORKDIR=""
    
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
            -w|--workdir)
                WORKDIR="$2"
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
    
    if [ -z "$WORKDIR" ]; then
        WORKDIR="."
        # Auto-detect nodev or noexec on current directory
        if ! mknod ".test-dev-null" c 1 3 2>/dev/null; then
            log "WARNING" "Current directory does not support mknod (likely mounted with nodev)."
            log "WARNING" "Falling back to /var/tmp/echo-vm-build for workspace..."
            WORKDIR="/var/tmp/echo-vm-build"
            mkdir -p "$WORKDIR"
        else
            rm -f ".test-dev-null"
        fi
    fi
    export WORKDIR

    check_dependencies
    
    mkdir -p "$OUTPUT_DIR"
    
    for VARIANT in "${VARIANTS[@]}"; do
        for ARCH in "${ARCHS[@]}"; do
            for EDITION in "${EDITIONS[@]}"; do
                local TARGET_DIR="${WORKDIR}/${EDITION}-${ARCH}-${VARIANT}"
                log "INFO" "Starting build for $EDITION-$ARCH ($VARIANT)"
                
                case $EDITION in
                    "home")
                        if [ ! -d "$TARGET_DIR" ]; then
                            bootstrap "$ARCH" "$EDITION" "$CODENAME" "$VARIANT"
                            configure_home "$ARCH" "$EDITION" "$VARIANT"
                        else
                            log "INFO" "Directory $TARGET_DIR already exists, skipping bootstrap and configuration."
                        fi
                        ;;
                    "security")
                        # If the Home Edition for this variant doesn't exist, create it first
                        if [ ! -d "${WORKDIR}/home-$ARCH-$VARIANT" ]; then
                            log "INFO" "Base Home Edition not found, building it first..."
                            bootstrap "$ARCH" "home" "$CODENAME" "$VARIANT"
                            configure_home "$ARCH" "home" "$VARIANT"
                        fi
                        
                        if [ ! -d "$TARGET_DIR" ]; then
                            configure_security "$ARCH" "$EDITION" "$VARIANT"
                        else
                            log "INFO" "Directory $TARGET_DIR already exists, skipping configuration."
                        fi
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
    
    log "SUCCESS" "All images have been built"
}

main "$@"