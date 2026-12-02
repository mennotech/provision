#!/usr/bin/env bash
# Run roles/<role>/install.sh for each active role.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

mt_run_role_scripts install
