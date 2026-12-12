#!/bin/bash
# shellcheck disable=SC2154,SC2155,SC2034

function build_vmdk {
    if [ ! -f "$OUTPUT_FILE.qcow2" ] \
        || [ "$(stat -c%s "$OUTPUT_FILE.qcow2" 2>/dev/null || echo 0)" -lt 1000000 ]; then
        log "WARNING" "qcow2 file not found or invalid. Creating qcow2 image first..."
        ( create_image "$ARCH" "$EDITION" "$VARIANT" "$VERSION" "qcow2" "$SIZE" "$BOOT_MODE" )
    fi

    log "INFO" "Converting image from qcow2 to $FORMAT..."
    qemu-img convert -f qcow2 -O "$FORMAT" "$OUTPUT_FILE.qcow2" "$OUTPUT_FILE.$FORMAT" \
        || error_exit "Unable to convert image from qcow2 to $FORMAT"

    log "INFO" "Moving final $FORMAT to output directory..."
    cp "$OUTPUT_FILE.$FORMAT" "$OUTPUT_DIR/" \
        || error_exit "Failed to copy $FORMAT image to output volume"

    log "SUCCESS" "$FORMAT image created: $OUTPUT_DIR/$(basename "$OUTPUT_FILE.$FORMAT")"
}
