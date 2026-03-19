#!/bin/bash

source ./scripts/builders/qcow2.sh
source ./scripts/builders/vmdk.sh
source ./scripts/builders/ova.sh
source ./scripts/builders/utm.sh

function create_image {
    source ./scripts/include/image_vars.sh "$@"
    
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
            build_qcow2
            ;;
            
        "vmdk"|"vdi")
            build_vmdk
            ;;
            
        "ova")
            build_ova
            ;;
            
        "utm")
            build_utm
            ;;
            
        *)
            error_exit "Unsupported image format: $FORMAT"
            ;;
    esac
    
    rm -rf "$TEMP"
    TEMP=""
    TEMP_GLOBAL=""
}
