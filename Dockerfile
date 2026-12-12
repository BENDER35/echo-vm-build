# Examples:
#
# Native build:
#   docker build -t echo-vm .
#   docker run --rm -it --privileged -v "$(pwd)/images":/echo/images echo-vm -e home -d mate -a arm64 -f utm
#
# Cross-platform build for amd64 (from arm64):
#   docker buildx build --platform linux/amd64 -t echo-vm-amd64 --load .
#   docker run --rm -it --privileged --platform linux/amd64 -v "$(pwd)/images":/echo/images echo-vm-amd64 -e home -d kde -a amd64 -f ova
#
# See build.sh for all available options
ARG TARGETPLATFORM=linux/arm64
FROM parrotsec/core:latest

ENV DEBIAN_FRONTEND=noninteractive

RUN echo 'Dpkg::Options { "--force-confdef"; "--force-confnew"; };' > /etc/apt/apt.conf.d/99force-conf

RUN apt-get update && apt-get upgrade -y && apt-get install -y \
    wget \
    gnupg2 \
    lsb-release \
    curl

# VirtualBox is only available for amd64 and is only needed for OVA export.
# On arm64 (e.g. Apple Silicon), we skip VirtualBox entirely.
# Under QEMU emulation (arm64 -> amd64), the Oracle repo may fail,
# so we fall back to the Debian repo's virtualbox package.
ARG TARGETARCH
RUN KEYRING="/usr/share/keyrings/oracle-virtualbox-2016.gpg"; \
    VBOX_REPO="deb [arch=amd64 signed-by=$KEYRING] https://download.virtualbox.org/virtualbox/debian bookworm contrib"; \
    if [ "$TARGETARCH" = "amd64" ] || [ "$(dpkg --print-architecture)" = "amd64" ]; then \
        oracle_install() { \
            wget -q https://www.virtualbox.org/download/oracle_vbox_2016.asc -O- \
                | gpg --dearmor --yes --output "$KEYRING" && \
            echo "$VBOX_REPO" > /etc/apt/sources.list.d/virtualbox.list && \
            apt-get update && \
            apt-get install -y --no-install-recommends virtualbox-7.0; \
        }; \
        oracle_install 2>&1 || { \
            echo "WARNING: Oracle VirtualBox install failed, trying Debian repo..." && \
            rm -f /etc/apt/sources.list.d/virtualbox.list && \
            apt-get update && \
            apt-get install -y --no-install-recommends virtualbox 2>&1 || \
            echo "WARNING: VirtualBox not installed. OVA format will not work."; \
        }; \
    fi

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
    debootstrap \
    rsync \
    qemu-utils \
    qemu-system-x86 \
    qemu-user-static \
    arch-test \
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
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /echo

COPY build.sh /echo/build.sh
COPY scripts/ /echo/scripts/
COPY settings/ /echo/settings/
COPY editions/ /echo/editions/
COPY assets/ /echo/assets/
RUN chmod +x /echo/build.sh
RUN cp /usr/share/debootstrap/scripts/lory /usr/share/debootstrap/scripts/echo

RUN mkdir -p /echo/images

ENTRYPOINT ["/echo/build.sh"]

CMD ["-e", "home", "-d", "kde", "-a", "arm64", "-f", "utm", "-s", "32G"]