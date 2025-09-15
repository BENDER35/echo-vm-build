# Example:
# docker build -t echo-vm .
# docker run --privileged -v /path/to/echo/images:/echo/images echo-vm -e security -a amd64 -f qcow2 -s 32G
# See build.sh for more options

FROM parrotsec/core:latest

RUN parrot-upgrade
RUN apt-get update && apt-get install -y \
    debootstrap \
    rsync \
    qemu-utils \
    qemu-system-x86 \
    qemu-user-static \
    qemu-system-arm \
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
COPY scripts/ /echo/scripts/
COPY settings/ /echo/settings/
COPY editions/ /echo/editions/
RUN chmod +x /echo/build.sh

RUN mkdir -p /echo/images

ENTRYPOINT ["/echo/build.sh"]

CMD ["-e", "home", "-a", "amd64", "-f", "ova", "-s", "32G"]

# docker run --rm -it --privileged -v "$(pwd)/images":/echo/images echo-vm -e home -d mate -a amd64 -f ova