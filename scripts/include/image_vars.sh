#!/bin/bash
# shellcheck disable=SC2034,SC2168

local ARCH=$1
local EDITION=$2
local VARIANT=$3
local VERSION=$4
local FORMAT=$5
local SIZE=$6
local BOOT_MODE=$7
local WORKDIR="${WORKDIR:-.}"
local TARGET_DIR="${WORKDIR}/${EDITION}-${ARCH}-${VARIANT}"

# Determine if we need to include the DE name in the filename.
# If the user requested only one DE (length of array is 1), we omit it.
local VARIANT_SUFFIX="-${VARIANT}"
if [ -n "${VARIANTS+x}" ] && [ "${#VARIANTS[@]}" -eq 1 ]; then
    VARIANT_SUFFIX=""
fi

# Example Base Name: Parrot-Home-KDE-7.1_amd64
local BASE_NAME="Parrot-$EDITION${VARIANT_SUFFIX}-${VERSION}_${ARCH}"
