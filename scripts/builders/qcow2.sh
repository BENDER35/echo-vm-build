#!/bin/bash
# shellcheck disable=SC2154,SC2155,SC2034

function build_qcow2 {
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
    if [ "$BOOT_MODE" == "bios" ]; then
        log "INFO" "Creating MBR partitions..."
        echo -e "o\nn\np\n1\n\n+512M\nn\np\n2\n\n\na\n1\np\nw" | fdisk "$LOOPDEV" || \
            error_exit "Unable to create new partitions"
    else
        log "INFO" "Creating GPT partitions..."
        echo -e "g\nn\n1\n\n+512M\nt\n1\nn\n2\n\n\np\nw" | fdisk "$LOOPDEV" || \
            error_exit "Unable to create new partitions"
    fi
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
    if [ "$BOOT_MODE" == "bios" ]; then
        mkfs.ext4 "$PART1" || error_exit "Unable to create ext4 filesystem"
    else
        mkfs.fat -F 32 "$PART1" || error_exit "Unable to create FAT32 filesystem"
    fi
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
    
    if [ "$BOOT_MODE" == "bios" ]; then
        mkdir -p "$TEMP/boot"
        mount "$PART1" "$TEMP/boot" || error_exit "Unable to mount boot partition"
    else
        mkdir -p "$TEMP/boot/efi"
        mount "$PART1" "$TEMP/boot/efi" || error_exit "Unable to mount EFI partition"
    fi

    sleep 2

    log "INFO" "Copying files to the system..."
    # Here we are *actually* copying the chroot files ($TARGET_DIR) into the image, 
    # excluding unnecessary pseudo filesystems (dev, proc, sys, run).
    # -PahqXH: progress, preserve attributes, extended attributes, hard links, reduce output.
    rsync -PahqXH --numeric-ids --exclude=/dev --exclude=/proc --exclude=/sys --exclude=/run "$TARGET_DIR/" "$TEMP/" || \
        error_exit "Unable to copy files to the system"

    _mount "$TEMP" # Check ./mount_utils.sh

    log "INFO" "Creating /etc/fstab..."
    mkdir -p "$TEMP/etc"
    local UUID_PART1=$(blkid -s UUID -o value "$PART1")
    local UUID_PART2=$(blkid -s UUID -o value "$PART2")
    
    if [ -z "$UUID_PART1" ] || [ -z "$UUID_PART2" ]; then
        error_exit "Failed to retrieve UUIDs for partitions"
    fi

    if [ "$BOOT_MODE" == "bios" ]; then
        echo "UUID=$UUID_PART1 /boot ext4 defaults 0 2" > "$TEMP/etc/fstab"
    else
        echo "UUID=$UUID_PART1 /boot/efi vfat defaults 0 2" > "$TEMP/etc/fstab"
    fi
    echo "UUID=$UUID_PART2 / btrfs subvol=@,autodefrag,noatime,nodiratime,discard=async,compress=zstd:10 0 1" >> "$TEMP/etc/fstab"
    echo "UUID=$UUID_PART2 /home btrfs subvol=@home,autodefrag,noatime,nodiratime,discard=async 0 2" >> "$TEMP/etc/fstab"

    log "INFO" "Installing GRUB..."

    local GRUB_TARGET=""
    if [ "$BOOT_MODE" == "bios" ]; then
        GRUB_TARGET="i386-pc"
        log "INFO" "Installing GRUB for BIOS..."
        chroot "$TEMP" bash -c "grub-install --target=$GRUB_TARGET $LOOPDEV" || error_exit "Unable to install GRUB for BIOS"
    else
        if [ "$ARCH" == "amd64" ]; then
            GRUB_TARGET="x86_64-efi"
        elif [ "$ARCH" == "arm64" ]; then
            GRUB_TARGET="arm64-efi"
        else
            error_exit "Unsupported architecture for GRUB: $ARCH"
        fi
        log "INFO" "Installing GRUB for UEFI..."
        chroot "$TEMP" bash -c "grub-install --target=$GRUB_TARGET"
        chroot "$TEMP" bash -c "grub-install --target=$GRUB_TARGET --removable" || error_exit "Unable to install GRUB for $ARCH"
    fi
    # Always regenerate initramfs and update GRUB config
    chroot "$TEMP" bash -c "update-initramfs -u" || error_exit "Error updating initramfs..."
    chroot "$TEMP" bash -c "update-grub" || error_exit "Error updating GRUB..."

    log "INFO" "Sanitizing GRUB configuration"
    chroot "$TEMP" sed -i "s|/dev/mapper/${LOOPBASENAME}p2|UUID=${UUID_PART2}|g" /boot/grub/grub.cfg
    chroot "$TEMP" sed -i "s|/dev/mapper/${LOOPBASENAME}p1|UUID=${UUID_PART1}|g" /boot/grub/grub.cfg

    _umount "$TEMP"
    if [ "$BOOT_MODE" == "bios" ]; then
        umount "$TEMP/boot" || true
    else
        umount "$TEMP/boot/efi" || true
    fi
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
}
