#!/bin/bash

# If the command or package is not found, the script exits with an error message
function check_command {
    command -v "$1" >/dev/null 2>&1 || dpkg -s "$1" >/dev/null 2>&1 || error_exit "$1 is not installed. Install it using 'apt install $1'"
}