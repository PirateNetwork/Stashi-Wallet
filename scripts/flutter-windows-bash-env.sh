# The pinned Flutter action calls unzip to expand the Windows SDK.
# Scope this adapter to that action and use the ZIP-capable Windows tar.
unzip() {
    if [[ $# != 5 || $1 != -q || $2 != -o || $4 != -d ]]; then
        printf '%s\n' 'Expected unzip -q -o ARCHIVE -d DESTINATION' >&2
        return 2
    fi

    local archive destination
    archive=$(cygpath -aw -- "$3") || return
    destination=$(cygpath -aw -- "$5") || return
    MSYS2_ARG_CONV_EXCL='*' "$SYSTEMROOT/System32/tar.exe" -xf "$archive" -C "$destination"
}
