# Whose build this is, for the shell tools (docs/identity.md). Source it:
#     . "$NATIVE/tools/identity.sh" || exit 1
# and every WOL_… line of native/Identity.xcconfig is a shell variable ($WOL_BUNDLE_ID,
# $WOL_TEAM_ID, $WOL_DEVICE_IPAD, …), each $(WOL_…) in a value replaced by the line that set it.
# It reads the file beside this checkout's tools and nothing else, and it fails (status 1, a line
# on stderr) rather than leave a name empty: an empty bundle id in a `pgrep -f` or a `defaults`
# call would match everything. Plain bash 3.2, no Python: launchd runs speed-nightly.sh with it.
# server/identity.py reads the same file for the Python tools; tests/test_identity.py checks the two agree.

_wol_identity_file="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/Identity.xcconfig"
_wol_identity_assignment='^[[:space:]]*(WOL_[A-Z0-9_]+)[[:space:]]*=[[:space:]]*(.*)$'
_wol_identity_plain='^[A-Za-z0-9._$()-]+$'
_wol_identity_reference='^(.*)\$\((WOL_[A-Z0-9_]+)\)(.*)$'
_wol_identity_trailing='^(.*[^[:space:]])[[:space:]]+$'
_wol_identity_failed=""

if [ ! -r "$_wol_identity_file" ]; then
    _wol_identity_failed="can't read $_wol_identity_file"
else
    while IFS= read -r _wol_identity_line || [ -n "$_wol_identity_line" ]; do
        _wol_identity_line="${_wol_identity_line%%//*}"
        [[ "$_wol_identity_line" =~ $_wol_identity_assignment ]] || continue
        _wol_identity_name="${BASH_REMATCH[1]}"
        _wol_identity_value="${BASH_REMATCH[2]}"
        [[ "$_wol_identity_value" =~ $_wol_identity_trailing ]] && _wol_identity_value="${BASH_REMATCH[1]}"
        if ! [[ "$_wol_identity_value" =~ $_wol_identity_plain ]]; then
            _wol_identity_failed="$_wol_identity_name isn't letters, digits, dots and hyphens or \$(WOL_…) of a line above it"
            break
        fi
        while [[ "$_wol_identity_value" =~ $_wol_identity_reference ]]; do
            _wol_identity_before="${BASH_REMATCH[1]}"
            _wol_identity_named="_wol_identity_set_${BASH_REMATCH[2]}"
            _wol_identity_after="${BASH_REMATCH[3]}"
            if [ -z "${!_wol_identity_named:-}" ]; then
                _wol_identity_failed="$_wol_identity_name names \$(${BASH_REMATCH[2]}), which no line above it sets"
                break 2
            fi
            _wol_identity_value="$_wol_identity_before${!_wol_identity_named}$_wol_identity_after"
        done
        case "$_wol_identity_value" in *'$'*|*'('*|*')'*)
            _wol_identity_failed="$_wol_identity_name names a setting that is not a WOL_… line above it"
            break ;;
        esac
        # Kept under a name of this file's own too, so a $(WOL_…) reference never reads a
        # variable the caller's environment happened to carry.
        printf -v "_wol_identity_set_$_wol_identity_name" '%s' "$_wol_identity_value"
        printf -v "$_wol_identity_name" '%s' "$_wol_identity_value"
    done < "$_wol_identity_file"
fi

if [ -z "$_wol_identity_failed" ]; then
    for _wol_identity_name in WOL_TEAM_ID WOL_BUNDLE_PREFIX WOL_BUNDLE_ID WOL_BUNDLE_ID_PUBLIC WOL_ICLOUD_CONTAINER \
            WOL_ICLOUD_CONTAINER_PUBLIC WOL_APP_GROUP WOL_SLOTS_APP_GROUP WOL_DEVICE_IPAD WOL_DEVICE_IPHONE; do
        _wol_identity_named="_wol_identity_set_$_wol_identity_name"
        [ -n "${!_wol_identity_named:-}" ] || { _wol_identity_failed="$_wol_identity_file doesn't set $_wol_identity_name"; break; }
    done
fi

if [ -n "$_wol_identity_failed" ]; then
    echo "identity.sh: $_wol_identity_failed" >&2
    return 1 2>/dev/null || exit 1
fi
