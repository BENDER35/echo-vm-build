#!/bin/bash

function _probe_chroot_architecture {
    local arch=$1
    local workdir="${WORKDIR:-.}"
    local probe_dir result=0

    mkdir -p "$workdir" || error_exit "Unable to create workspace $workdir"
    probe_dir=$(mktemp -d "$workdir/.arch-check.XXXXXXXX") \
        || error_exit "Unable to create architecture probe directory"

    # An empty chroot also checks that the interpreter survives root changes.
    arch-test -c "$probe_dir" "$arch" || result=$?
    rm -rf "$probe_dir" || error_exit "Unable to remove $probe_dir"
    return "$result"
}

function _binfmt_handler_ready {
    local entry=$1

    [ -r "$entry" ] \
        && grep -qx 'enabled' "$entry" \
        && grep -Eq '^flags: [A-Z]*F[A-Z]*$' "$entry"
}

function _register_binfmt_handler {
    local handler=$1
    local definition=$2
    local registry=$3
    local registration

    if ! mountpoint -q "$registry"; then
        mount -t binfmt_misc binfmt_misc "$registry" \
            || error_exit "Cannot mount binfmt_misc; use a privileged Linux worker with binfmt_misc support"
    fi

    grep -qx 'enabled' "$registry/status" \
        || error_exit "binfmt_misc is disabled; enable it on the worker host"

    if [ -e "$registry/$handler" ]; then
        _binfmt_handler_ready "$registry/$handler" \
            || error_exit "$handler is disabled or lacks the F flag; repair it on the worker host without resetting other handlers"
        return
    fi

    [ -r "$definition" ] \
        || error_exit "Missing $definition; install qemu-user-static"
    registration=$(grep -m 1 "^:${handler}:" "$definition") \
        || error_exit "No $handler registration found in $definition"
    [[ "${registration##*:}" == *F* ]] \
        || error_exit "$definition must enable the F flag for chroot execution"

    # Use the packaged ELF definition without resetting shared registrations.
    if ! printf '%s\n' "$registration" > "$registry/register"; then
        if _binfmt_handler_ready "$registry/$handler"; then
            log "WARNING" "Registration failed; reusing an enabled $handler"
        else
            error_exit "Unable to register $handler; configure emulation on the worker host"
        fi
    fi
}

function prepare_architectures {
    local host_arch arch handler definition directory result

    host_arch=$(dpkg --print-architecture) \
        || error_exit "Unable to determine the host architecture"

    for arch in "$@"; do
        if [ "$arch" = "$host_arch" ]; then
            continue
        fi

        case "$arch" in
            arm64) handler="qemu-aarch64" ;;
            amd64) handler="qemu-x86_64" ;;
            *) error_exit "Unsupported cross-build architecture: $arch" ;;
        esac

        command -v arch-test >/dev/null 2>&1 \
            || error_exit "Cross-builds require arch-test; install it before building"

        log "INFO" "Checking $arch execution in a chroot on $host_arch..."
        result=0
        _probe_chroot_architecture "$arch" || result=$?
        case "$result" in
            0)
                log "SUCCESS" "$arch chroot execution is available"
                continue
                ;;
            1) log "INFO" "Preparing $handler for cross-builds..." ;;
            *) error_exit "Architecture probe for $arch failed with status $result" ;;
        esac

        definition="/usr/lib/binfmt.d/$handler.conf"
        for directory in /etc/binfmt.d /run/binfmt.d /usr/local/lib/binfmt.d; do
            if [ -e "$directory/$handler.conf" ]; then
                definition="$directory/$handler.conf"
                break
            fi
        done

        _register_binfmt_handler "$handler" "$definition" \
            /proc/sys/fs/binfmt_misc
        _probe_chroot_architecture "$arch" \
            || error_exit "Cannot execute $arch in a chroot; the worker needs a working static QEMU interpreter with the binfmt_misc F flag"
        log "SUCCESS" "$arch cross-build emulation is ready"
    done
}
