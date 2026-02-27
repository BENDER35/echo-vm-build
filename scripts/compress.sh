#!/bin/bash

# Only proceed with compression if the COMPRESS flag is set to true.
function compress_images {
    local ARCH=$1
    local EDITION=$2
    local VERSION=$3
    local VARIANT=$4

    local VARIANT_SUFFIX="-${VARIANT}"
    if [ "${#VARIANTS[@]}" -eq 1 ]; then
        VARIANT_SUFFIX=""
    fi

    local OUTPUT_FILE="$OUTPUT_DIR/Parrot-$EDITION${VARIANT_SUFFIX}-${VERSION}_$ARCH"
    
    if [ "$COMPRESS" = true ]; then
        for FORMAT in "${IMAGE_FORMATS[@]}"; do
            # Skip compression for utm as we already created a tar.gz archive
            if [ "$FORMAT" = "utm" ]; then
                continue
            fi
            
            if [ -f "$OUTPUT_FILE.$FORMAT" ]; then
                log "INFO" "Compressing the $FORMAT image..."
                xz -T0 -v "$OUTPUT_FILE.$FORMAT"
                log "SUCCESS" "Image compressed: $OUTPUT_FILE.$FORMAT.xz"
            fi
        done
    fi
}