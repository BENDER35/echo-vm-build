#!/bin/bash
# Logger script to handle logging messages with different severity levels

# Define color codes for terminal output to enhance readability
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[0;33m'
NC='\033[0m'

function log {
    local level=$1
    local message=$2
    local color=$NC
    
    case $level in
        "INFO") color=$BLUE ;;
        "SUCCESS") color=$GREEN ;;
        "WARNING") color=$YELLOW ;;
        "ERROR") color=$RED ;;
    esac
    
    echo -e "${color}[$level]${NC} $message"
    
    if [ -n "${LOG_FILE:-}" ]; then
        local TIMESTAMP
        TIMESTAMP="$(date '+%Y-%m-%d %H:%M:%S')"
        echo "[$TIMESTAMP] [$level] $message" >> "$LOG_FILE"
    fi
}

if [ -n "${LOG_FILE:-}" ] && [ -z "${_ECHO_VM_LOGGING_REDIRECTED:-}" ]; then
    touch "$LOG_FILE"
    exec 2> >(tee -a "$LOG_FILE" >&2)
    _ECHO_VM_LOGGING_REDIRECTED=1
fi
