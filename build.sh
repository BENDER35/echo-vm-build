#!/bin/bash
VERSION=$1
CODENAME=lory
set -e -o pipefail

function _mount {
	mkdir -p $1/proc $1/sys $1/dev $1/run
    mount --make-slave -t proc proc $1/proc/
    mount --make-slave -t sysfs sysfs $1/sys/
    mount --make-slave -t devtmpfs dev $1/dev/
    mkdir -p $1/dev/pts/
    mount --make-slave -t devpts devpts $1/dev/pts/
    mount --make-slave -t tmpfs tmpfs $1/run/
    mount --make-slave -t tmpfs tmpfs $1/tmp/
    mount --make-slave -t tmpfs tmpfs $1/var/tmp/
    sleep 2
}

function _umount {
    umount -df $1/dev/pts || true
    umount -dfR $1/dev
    umount -df $1/proc/sys/fs/binfmt_misc || true
    umount -df $1/proc/
    umount -df $1/sys/
    umount -df $1/run/
    umount -df $1/tmp/
    umount -df $1/var/tmp/
    sleep 5
}

function bootstrap {
	ARCH=$1
	EDITION=$2
	CODENAME=$3

	echo "Building $EDITION-$ARCH"

	rm -r $EDITION-$ARCH/ || true
	debootstrap --arch=$ARCH --components=main,contrib,non-free,non-free-firmware --include=gnupg2,nano,base-files,qemu-user-static --exclude=parrot-core,debian-archive-keyring $CODENAME $EDITION-$ARCH https://deb.parrot.sh/direct/parrot/
	
	echo "Customizing $EDITION-$ARCH"

	_mount $EDITION-$ARCH
    chroot $EDITION-$ARCH bash -c "apt update && echo | apt -y install parrot-core"
    mkdir -p $EDITION-$ARCH/var/tmp $EDITION-$ARCH/tmp
    _umount $EDITION-$ARCH

    rm -rf $EDITION-$ARCH/var/cache/apt/* $EDITION-$ARCH/var/lib/apt/lists/*

	echo "Done $EDITION-$ARCH"
}

function configure_home {
	ARCH=$1
	EDITION=$2

	_mount $EDITION-$ARCH
    chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt update && apt -y install xserver-xorg-input-all xserver-xorg-video-all"
	chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y install linux-image-$ARCH linux-headers-$ARCH grub-efi-$ARCH"
	chroot $EDITION-$ARCH bash -c "echo | DEBIAN_FRONTEND=noninteractive apt -y install locales locales-all plymouth plymouth-themes tasksel cryptsetup cryptsetup-nuke-password iw lvm2 mdadm parted gpart bash-completion rng-tools5 haveged"
	chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y install neovim inxi neofetch htop nload iftop jfsutils hfsplus hfsutils btrfs-progs e2fsprogs dosfstools mtools reiser4progs reiserfsprogs xfsprogs xfsdump ntfs-3g libfsapfs1 libfsapfs-utils apparmor apparmor-profiles apparmor-profiles-extra apparmor-utils apparmor-easyprof apparmor-notify"
	chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y install qemu-guest-agent spice-vdagent open-vm-tools-desktop"
	chroot $EDITION-$ARCH bash -c "apt -y -t lory-backports install virtualbox-guest-x11 parrot-meta-privacy" || true
	chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y -t lory-backports install parrot-meta-devel parrot-meta-crypto parrot-interface parrot-interface-home parrot-desktop-mate parrot-meta-devel codium golang-go nodejs npm default-jdk python3-pip git podman podman-docker flatpak flatpak-xdg-utils firefox-esr chromium- mate-user-guide- pocketsphinx-en-us- libreoffice-help-en-us- mythes-en-us- libreoffice-help-common- espeak-ng-data-"
	chroot $EDITION-$ARCH bash -c "/usr/share/parrot-menu/update-launchers"
	chroot $EDITION-$ARCH bash -c "cp /etc/lightdm/slick-greeter-$EDITION.conf /etc/lightdm/slick-greeter.conf || true"
	chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt update && apt -y full-upgrade -t lory-backports"
	chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y autoremove --purge && apt clean"
	chroot $EDITION-$ARCH bash -c "systemctl disable postgres || true; systemctl disable gsad || true; systemctl disable redis-server || true; systemctl disable xrdp || true; systemctl disable opensnitch || true; systemctl disable ssh || true"
	chroot $EDITION-$ARCH bash -c "flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo"
	chroot $EDITION-$ARCH bash -c "update-initramfs -u"
	chroot $EDITION-$ARCH bash -c "useradd -m -s /bin/bash -p \"\$(openssl passwd parrot)\" user"
	echo -e "Username: user\nPassword: parrot\n\nChange password using the passwd command" > $EDITION-$ARCH/home/user/Desktop/password.txt
	echo -e "# Host addresses\n127.0.0.1  localhost\n127.0.1.1  parrot\n::1        localhost ip6-localhost ip6-loopback\nff02::1    ip6-allnodes\nff02::2    ip6-allrouters\n# Others" > $EDITION-$ARCH/etc/hosts
	echo -e "parrot" > $EDITION-$ARCH/etc/hostname
	chroot $EDITION-$ARCH bash -c 'for group in dialout cdrom floppy sudo audio dip video plugdev netdev bluetooth lpadmin scanner docker; do adduser user $group || true; done'
	chroot $EDITION-$ARCH bash -c "sed -i \"s/#autologin-user=/autologin-user=user/\" /etc/lightdm/lightdm.conf"
	chroot $EDITION-$ARCH bash -c "echo \"user ALL=(ALL) NOPASSWD: ALL\" > /etc/sudoers.d/20-parrot-virtual"
    find $EDITION-$ARCH -type d -delete -name __pycache__ || true
    rm $EDITION-$ARCH/root/.bash_history || true
    _umount $EDITION-$ARCH	
}

function configure_security {
    ARCH=$1
    EDITION=$2
    cp -rp --reflink home-$ARCH $EDITION-$ARCH
    _mount $EDITION-$ARCH
    chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y install parrot-tools-full"
    chroot $EDITION-$ARCH bash -c "cp /etc/lightdm/slick-greeter-security.conf /etc/lightdm/slick-greeter.conf || true"
    chroot $EDITION-$ARCH bash -c "DEBIAN_FRONTEND=noninteractive apt -y autoremove --purge && apt clean"
    #chroot $EDITION-$ARCH bash -c "flatpak -y install flathub com.getpostman.Postman"
    chroot $EDITION-$ARCH bash -c "systemctl disable postgres || true; systemctl disable gsad || true; systemctl disable redis-server || true; systemctl disable xrdp || true; systemctl disable opensnitch || true;true; systemctl disable ssh || true"
    find $EDITION-$ARCH -type d -delete -name __pycache__ || true
    rm $EDITION-$ARCH/root/.bash_history || true
    _umount $EDITION-$ARCH
}

function image {
	ARCH=$1
	EDITION=$2
	VERSION=$3
	TEMP=$(mktemp -d)
	echo "Assembling virtual image"
	qemu-img create -f qcow2 Parrot-$EDITION-${VERSION}_$ARCH.qcow2 64G
	modprobe nbd max_part=4
	sleep 2
	qemu-nbd --connect /dev/nbd0 Parrot-$EDITION-${VERSION}_$ARCH.qcow2
	sleep 2
	echo -e "g
n
1

+50M
t
1
n
2


p
w" | fdisk /dev/nbd0
    mkfs.fat -F 32 /dev/nbd0p1
    mkfs.btrfs /dev/nbd0p2
    mount /dev/nbd0p2 $TEMP
    btrfs subvol create $TEMP/@
    btrfs subvol create $TEMP/@home
    umount $TEMP
    sleep 2
    mount -o subvol=@,autodefrag,compress=zstd:15 /dev/nbd0p2 $TEMP
    mkdir -p $TEMP/home
    mount -o subvol=@home,autodefrag,compress=zstd:15 /dev/nbd0p2 $TEMP/home
    mkdir -p $TEMP/boot/efi
    mount /dev/nbd0p1 $TEMP/boot/efi
    sleep 2
    rsync -Pah --exclude=dev --exclude=proc --exclude=sys --exclude=run $EDITION-$ARCH/ $TEMP/
    _mount $TEMP
    echo $(blkid | grep nbd0p1 | cut -d' ' -f2) /boot/efi vfat defaults 0 2 > $TEMP/etc/fstab
    echo $(blkid | grep nbd0p2 | cut -d' ' -f2) / btrfs subvol=@,autodefrag,compress=zstd:10 0 1 >> $TEMP/etc/fstab
    echo $(blkid | grep nbd0p2 | cut -d' ' -f2) /home btrfs subvol=@home,autodefrag 0 2 >> $TEMP/etc/fstab
    chroot $TEMP bash -c "grub-install;grub-install --removable"
    chroot $TEMP bash -c "update-initramfs -u"
    chroot $TEMP bash -c "update-grub"
    _umount $TEMP
    umount $TEMP/boot/efi
    umount $TEMP/home
    umount $TEMP
    sleep 2
    qemu-nbd --disconnect /dev/nbd0
    sleep 2
    vboxmanage clonehd Parrot-$EDITION-${VERSION}_$ARCH.qcow2 Parrot-$EDITION-${VERSION}_$ARCH.vmdk --format vmdk || true
}

mkdir -p images
for ARCH in amd64 arm64; do
    bootstrap $ARCH home $CODENAME
   	configure_home $ARCH home $CODENAME
   	image $ARCH home $VERSION
   	configure_security $ARCH security $VERSION
   	image $ARCH security $VERSION
done
mv Parrot-* images/
for file in images/*.qcow2 images/*.vmdk; do xz -T0 -v --best --extreme $file $file.xz || true; done
