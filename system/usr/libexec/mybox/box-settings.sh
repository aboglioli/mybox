# shellcheck shell=bash
# Sourced. The settings the owner gave the box as MYBOX_* variables of the
# container. PID 1 does not pass its environment to units, so a unit's script
# reads them from there.
#
# Environment, for tests: MYBOX_INIT_ENVIRON (default /proc/1/environ)

# keep-id maps exactly this uid of the box to the host account that owns it.
# shellcheck disable=SC2034  # for the scripts that source this file
readonly DEFAULT_LOGIN_UID=1000

# Exports every MYBOX_* variable of the container that this process does not
# have already: what a unit sets itself wins.
export_box_settings() {
    local key value
    while IFS='=' read -r -d '' key value; do
        if [[ $key == MYBOX_* && -z ${!key:-} ]]; then
            export "$key=$value"
        fi
    done < "${MYBOX_INIT_ENVIRON:-/proc/1/environ}"
}
