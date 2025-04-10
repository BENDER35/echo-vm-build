FROM parrotsec/core:latest

RUN parrot-upgrade
RUN apt-get update && apt-get install -y \
    debootstrap \
    rsync \
    qemu-utils \
    qemu-system-x86 \
    qemu-user-static \
    btrfs-progs \
    xz-utils \
    fdisk \
    dosfstools \
    uuid-runtime \
    kmod \
    lsof \
    util-linux \
    gnupg2 \
    curl \
    coreutils \
    parted \
    tar \
    kpartx \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /echo

COPY build.sh /echo/build.sh
RUN chmod +x /echo/build.sh

RUN mkdir -p /echo/images

ENTRYPOINT ["/echo/build.sh", "-e", "home", "-a", "arm64", "-f", "qcow2", "-s", "16G"]