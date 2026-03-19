#!/bin/bash
# shellcheck disable=SC2034,SC2168

local ARCH=$1
local EDITION=$2
local VARIANT=$3
local WORKDIR="${WORKDIR:-.}"
local TARGET_DIR="${WORKDIR}/${EDITION}-${ARCH}-${VARIANT}"
