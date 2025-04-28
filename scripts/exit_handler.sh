#!/bin/bash

source ../scripts/logging.sh

function error_exit {
    log "ERROR" "$1"
    exit 1 
}