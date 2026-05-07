#!/bin/bash
# shellcheck disable=SC2034
# This file contains the default values for the script
# and can be overridden by the user in the config file.

VERSION="7.2.1"
CODENAME="echo"
MIRROR="deb.parrot.sh/parrot"
BACKPORTS="${CODENAME}-backports"
DEFAULT_EDITIONS=("home" "security")
DEFAULT_ARCHS=("amd64" "arm64")
DEFAULT_VARIANTS=("xfce" "mate" "gnome" "kde")
IMAGE_FORMATS=("qcow2" "vmdk" "vdi" "ova" "utm") # List of supported image formats
DEFAULT_IMAGE_FORMATS=("qcow2")
DEFAULT_IMAGE_SIZE="64G" # Default image size; can be adjusted as needed (e.g. 32G, 64G, 128G, etc...)
COMPRESS=false
OUTPUT_DIR="images" # Default directory where the created images will be stored
LOG_FILE="build.log" # File where errors and logs will be saved
DEFAULT_BOOT_MODE="uefi" # Default boot mode (uefi or bios)