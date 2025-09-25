# Build scripts for creating a ParrotOS virtual machine image (OVA, VDI, VMDK, UTM)

# Table of Contents
- [Introduction](#introduction)
- [Main Image Creation Process](#image-creation-process)
- [Requirements](#requirements)
- [Build Example](#build-example)

# Introduction

This repository contains all the scripts to build a full ParrotOS virtual machine image. The scripts automate the process of creating a bootable image with the necessary partitions and configurations.

# Image Creation Process

The qcow2 image is the basis for all other formats, so it will be created first and probably reused.

![Image Creation Process](./assets/image_creation_process.png)

# Requirements

GNU/Linux (Debian or ParrotOS) system with the following tools installed:
- `bash`, `debootstrap`, `chroot`, `qemu-img`, `losetup`, `qemu-nbd`, `xz`, `kpartx`, `rsync`, and `grub` installed.

```
$ sudo apt update && sudo apt install debootstrap chroot qemu-img qemu-nbd losetup xz kpartx rsync grub
```

For Windows or MacOS, you can create them by using Docker. Please check the [Dockerfile](./Dockerfile) for more details.

# Build Example

```
$ ./build.sh --version 7.0 --editions home --variant gnome --archs amd64 --formats qcow2,vmdk
```

Some options can be changed, please look at [settings/config.sh](./settings/config.sh).

## Options

- **`-h, --help`**  
  Show this help message.

- **`-v, --version VERSION`**  
  Specify the version (default: 7.0).

- **`-e, --editions EDITIONS`**  
  Specify the editions to create.  
  **Possible values:** `home`, `security`.

- **`-d, --variant VARIANT`**  
  Specify the desktop environment.  
  **Possible values:** `xfce`, `mate`, `gnome`, `kde`.

- **`-a, --archs ARCHS`**  
  Specify the architectures to create.  
  **Possible values:** `amd64`, `arm64`.

- **`-f, --formats FORMATS`**  
  Specify the image formats to create.  
  **Available formats:** qcow2, vmdk, vdi, ova, utm 

  **Note:** the `utm` format is specifically for UTM on macOS.

- **`-s, --size SIZE`**  
  Specify the image size (default: 64G).

- **`-o, --output DIR`**  
  Specify the output directory (default: images).

- **`-n, --no-compress`**  
  Do not compress the final images.
