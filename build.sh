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

source ./scripts/cleanup.sh
source ./scripts/create_image.sh

trap cleanup EXIT INT TERM

function show_usage {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -h, --help                Show this help message"
    echo "  -v, --version VERSION     Specify the version (default: $VERSION)"
    echo "  -c, --codename CODENAME   Specify the codename (default: $CODENAME)"
    echo "  -e, --editions EDITIONS   Specify the editions"
    echo "                            (default: ${DEFAULT_EDITIONS[*]})"
    echo "                            Possible values: home, security"
    echo "  -d, --variant VARIANT     Specify the desktop enviroment"
    echo "                            (default: ${DEFAULT_VARIANTS[*]})"
    echo "                            Possible values: xfce, mate, gnome, kde"
    echo "  -a, --archs ARCHS         Specify the architectures"
    echo "                            (default: ${DEFAULT_ARCHS[*]})"
    echo "                            Possible values: amd64, arm64"
    echo "  -f, --formats FORMATS     Specify the image formats"
    echo "                            (default: ${DEFAULT_IMAGE_FORMATS[*]})"
    echo "                            Available values: ${IMAGE_FORMATS[*]}"
    echo "                            Note: 'utm' is for UTM on macOS"
    echo "  -s, --size SIZE           Specify the image size"
    echo "                            (default: $DEFAULT_IMAGE_SIZE)"
    echo "  -o, --output DIR          Specify the output directory"
    echo "                            (default: $OUTPUT_DIR)"
    echo "  -w, --workdir DIR         Specify the working directory"
    echo "  --compress                Compress final images with xz"
    echo "  -n, --no-compress         Do not compress the final images"
    echo "  --bios                    Build with Legacy BIOS (not UEFI)"
    echo ""
    echo "Examples:"
    echo "  $0 --version 7.5 --editions home --variant gnome \\"
    echo "      --archs amd64 --formats qcow2,vmdk"
    echo "  $0 -v 7.5 -e security -a amd64 -f ova -s 32G -d kde"
    echo ""
    exit 0
}

function require_option_value {
    local option=$1
    local value=${2:-}

    if [ -z "$value" ] || [[ "$value" == -* ]]; then
        error_exit "Option $option requires a value"
    fi
}

function require_csv_option_value {
    local option=$1
    local value=${2:-}

    require_option_value "$option" "$value"

    if [[ "$value" == ","* || "$value" == *"," || "$value" == *",,"* ]]; then
        error_exit "Option $option contains an empty value"
    fi
}

function main {
    EDITIONS=("${DEFAULT_EDITIONS[@]}")
    VARIANTS=("${DEFAULT_VARIANTS[@]}")
    ARCHS=("${DEFAULT_ARCHS[@]}")
    FORMATS=("${DEFAULT_IMAGE_FORMATS[@]}")
    IMAGE_SIZE="$DEFAULT_IMAGE_SIZE"
    WORKDIR=""
    BOOT_MODE="$DEFAULT_BOOT_MODE"
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            -h|--help)
                show_usage
                ;;
            -v|--version)
                require_option_value "$1" "${2:-}"
                VERSION="$2"
                shift 2
                ;;
            -c|--codename)
                require_option_value "$1" "${2:-}"
                CODENAME="$2"
                shift 2
                ;;
            # Split comma-separated editions into an array.    
            -e|--editions)
                require_csv_option_value "$1" "${2:-}"
                IFS=',' read -ra EDITIONS <<< "$2"
                shift 2
                ;;
            -d|--variant)
                require_csv_option_value "$1" "${2:-}"
                IFS=',' read -ra VARIANTS <<< "$2"
                shift 2
                ;;
            -a|--archs)
                require_csv_option_value "$1" "${2:-}"
                IFS=',' read -ra ARCHS <<< "$2"
                shift 2
                ;;
            -f|--formats)
                require_csv_option_value "$1" "${2:-}"
                IFS=',' read -ra FORMATS <<< "$2"
                shift 2
                ;;
            -s|--size)
                require_option_value "$1" "${2:-}"
                IMAGE_SIZE="$2"
                shift 2
                ;;
            -o|--output)
                require_option_value "$1" "${2:-}"
                OUTPUT_DIR="$2"
                shift 2
                ;;
            -w|--workdir)
                require_option_value "$1" "${2:-}"
                WORKDIR="$2"
                shift 2
                ;;
            --compress)
                COMPRESS=true
                shift
                ;;
            -n|--no-compress)
                COMPRESS=false
                shift
                ;;
            --bios)
                BOOT_MODE="bios"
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

        if [[ "$BOOT_MODE" == "bios" && "$ARCH" == "arm64" ]]; then
            error_exit "BIOS boot mode is not supported on arm64 architecture"
        fi
    done
    
    for FORMAT in "${FORMATS[@]}"; do
        if [[ ! " ${IMAGE_FORMATS[*]} " =~ " ${FORMAT} " ]]; then
            error_exit "Invalid image format: $FORMAT"
        fi
        if [[ "$FORMAT" == "ova" && " ${ARCHS[*]} " == *" arm64 "* ]]; then
            error_exit "OVA images require amd64"
        fi
    done

    if [ "$EUID" -ne 0 ]; then
        error_exit "This script must be run as root"
    fi
    
    if [ -z "$WORKDIR" ]; then
        WORKDIR="."
        # Auto-detect nodev or noexec on current directory
        if ! mknod ".test-dev-null" c 1 3 2>/dev/null; then
            log "WARNING" "Current directory does not support mknod."
            log "WARNING" "Falling back to /var/tmp/echo-vm-build..."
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
                            bootstrap "$ARCH" "$EDITION" "$VARIANT" "$CODENAME"
                            configure_home "$ARCH" "$EDITION" "$VARIANT" "$BOOT_MODE"
                        else
                            log "INFO" "Skipping bootstrap and configuration."
                        fi
                        ;;
                    "security")
                        HOME_DIR="${WORKDIR}/home-$ARCH-$VARIANT"
                        if [ ! -d "$HOME_DIR" ]; then
                            log "INFO" "Base Home Edition not found, building it first..."
                            bootstrap "$ARCH" "home" "$VARIANT" "$CODENAME"
                            configure_home "$ARCH" "home" "$VARIANT" "$BOOT_MODE"
                        fi

                        if [ ! -d "$TARGET_DIR" ]; then
                            configure_security "$ARCH" "$EDITION" "$VARIANT" "$BOOT_MODE"
                        else
                            log "INFO" "Skipping configuration."
                        fi
                        ;;
                    *)
                        error_exit "Unsupported edition: $EDITION"
                        ;;
                esac

                for FORMAT in "${FORMATS[@]}"; do
                    create_image "$ARCH" "$EDITION" "$VARIANT" \
                        "$VERSION" "$FORMAT" "$IMAGE_SIZE" "$BOOT_MODE"
                done

                if [ "$COMPRESS" = true ]; then
                    compress_images "$ARCH" "$EDITION" "$VARIANT" "$VERSION"
                fi

                log "SUCCESS" "Build for $EDITION-$ARCH ($VARIANT) completed!"
            done
        done
    done
    
    log "SUCCESS" "All images have been built"
}

main "$@"