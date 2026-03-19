#!/bin/bash

source ./scripts/builders/qcow2.sh
source ./scripts/builders/vmdk.sh
source ./scripts/builders/ova.sh
source ./scripts/builders/utm.sh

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
    
    # All virtual images created are using this script originate from _.qcow2_
    #
    # This file is then converted to the desired format (vmdk, ova, vdi, utm) once
    # all the necessary changes have been made.
    case $FORMAT in
        "qcow2")
            build_qcow2 "$ARCH" "$EDITION" "$VERSION" "$SIZE" "$VARIANT" "$OUTPUT_FILE" "$TARGET_DIR" "$TEMP"
            ;;
            
        "vmdk"|"vdi")
            build_vmdk "$ARCH" "$EDITION" "$VERSION" "$SIZE" "$VARIANT" "$FORMAT" "$OUTPUT_FILE"
            ;;
            
        "ova")
            build_ova "$ARCH" "$EDITION" "$VERSION" "$SIZE" "$VARIANT" "$OUTPUT_FILE"
            ;;
            
        "utm")
            build_utm "$ARCH" "$EDITION" "$VERSION" "$SIZE" "$VARIANT" "$OUTPUT_FILE"
            ;;
            
        *)
            error_exit "Unsupported image format: $FORMAT"
            ;;
    esac
    
    rm -rf "$TEMP"
    TEMP=""
    TEMP_GLOBAL=""
}
