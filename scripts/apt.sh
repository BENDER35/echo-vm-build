#!/bin/bash

function rewrite_apt_mirror {
    awk -v from="https://$2" -v to="https://$3" '
        /^(deb(-src)?[[:blank:]]|URIs:[[:blank:]])/ {
            for (i = 2; i <= NF && $i !~ /^#/; i++) {
                if ($i == from || $i == from "/") {
                    $i = to
                }
            }
        }
        { print }
    ' "$1"
}

chroot_with_apt_mirror() (
    local target=$1
    shift

    if [[ "$MIRROR" == "$DEFAULT_MIRROR" ]]; then
        chroot "$target" "$@"
        return
    fi

    local config_dir guest_config_dir source
    config_dir=$(mktemp -d "$target/tmp/echo-apt.XXXXXXXX") \
        || error_exit "Unable to create temporary APT configuration"
    trap '
        rm -f -- "$config_dir"/apt.conf "$config_dir"/sources.list "$config_dir"/sources.list.d/*
        rmdir -- "$config_dir"/sources.list.d "$config_dir"
    ' EXIT
    guest_config_dir="/tmp/${config_dir##*/}"

    mkdir "$config_dir/sources.list.d" || error_exit "Unable to create temporary APT sources directory"
    if [[ -f "$target/etc/apt/sources.list" ]]; then
        rewrite_apt_mirror "$target/etc/apt/sources.list" "$DEFAULT_MIRROR" "$MIRROR" \
            > "$config_dir/sources.list" || error_exit "Unable to copy APT sources"
    fi
    for source in "$target/etc/apt/sources.list.d/"*.list "$target/etc/apt/sources.list.d/"*.sources; do
        [[ -f "$source" ]] || continue
        rewrite_apt_mirror "$source" "$DEFAULT_MIRROR" "$MIRROR" \
            > "$config_dir/sources.list.d/${source##*/}" || error_exit "Unable to copy APT source: $source"
    done
    cat > "$config_dir/apt.conf" <<EOF || error_exit "Unable to write temporary APT configuration"
Dir::Etc::sourcelist "$guest_config_dir/sources.list";
Dir::Etc::sourceparts "$guest_config_dir/sources.list.d";
EOF

    chroot "$target" env APT_CONFIG="$guest_config_dir/apt.conf" "$@"
)
