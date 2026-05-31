#!/bin/bash

# Only proceed with compression if the COMPRESS flag is set to true.
function compress_images {
    source ./scripts/include/image_vars.sh "$@"
    local OUTPUT_FILE="$OUTPUT_DIR/$BASE_NAME"
    
    if [ "$COMPRESS" = true ]; then
        for FORMAT in "${IMAGE_FORMATS[@]}"; do
            # Skip compression for utm as we already created a tar.gz archive
            if [ "$FORMAT" = "utm" ]; then
                continue
            fi
            
            if [ -f "$OUTPUT_FILE.$FORMAT" ]; then
                log "INFO" "Compressing the $FORMAT image..."
                xz -T0 -v "$OUTPUT_FILE.$FORMAT"
                log "SUCCESS" \
                    "Image compressed: $OUTPUT_FILE.$FORMAT.xz"
            fi
        done
    fi
}