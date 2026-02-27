# Example:
# docker build -t echo-vm .
# docker run --privileged -v /path/to/echo/images:/echo/images echo-vm -e security -a amd64 -f qcow2 -s 32G
# See build.sh for more options

FROM --platform=linux/amd64 parrotsec/core:latest

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get upgrade -y && apt-get install -y \
    wget \
    gnupg2 \
    lsb-release \
    curl

RUN wget -q https://www.virtualbox.org/download/oracle_vbox_2016.asc -O- | gpg --dearmor --yes --output /usr/share/keyrings/oracle-virtualbox-2016.gpg && \
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/oracle-virtualbox-2016.gpg] https://download.virtualbox.org/virtualbox/debian bookworm contrib" > /etc/apt/sources.list.d/virtualbox.list

RUN apt-get update && \
    wget http://ftp.debian.org/debian/pool/main/libv/libvpx/libvpx7_1.12.0-1+deb12u4_amd64.deb && \
    apt-get install -y ./libvpx7_*.deb && \
    apt-get install -y --no-install-recommends \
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
    coreutils \
    parted \
    tar \
    kpartx \
    virtualbox-7.0 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* ./libvpx7_*.deb

WORKDIR /echo

COPY build.sh /echo/build.sh
COPY scripts/ /echo/scripts/
COPY settings/ /echo/settings/
COPY editions/ /echo/editions/
RUN chmod +x /echo/build.sh
RUN cp /usr/share/debootstrap/scripts/lory /usr/share/debootstrap/scripts/echo

RUN mkdir -p /echo/images

ENTRYPOINT ["/echo/build.sh"]

CMD ["-e", "home", "-d", "kde", "-a", "amd64", "-f", "ova", "-s", "32G"]

# docker run --rm -it --privileged -v "$(pwd)/images":/echo/images echo-vm -e home -d mate -a amd64 -f ova