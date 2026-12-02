#!/usr/bin/env bash
# Show the machine's IPv4 address on the console login screen.
#
# agetty expands \4 in /etc/issue.d/*.issue to the interface's current IPv4
# address; the reload hooks redraw the prompt when the network comes up or
# changes. With several NICs, \4 shows the first one.
set -eu
# shellcheck source=../lib/common.sh
. "$(dirname "$0")/../lib/common.sh"

install -d /etc/issue.d
printf 'IPv4: \\4\n\n' > /etc/issue.d/mennotech-ip.issue

hook=$MT_PROVISION_ROOT/files/mennotech-issue-reload
install -D -m 755 "$hook" /etc/network/if-up.d/mennotech-issue-reload
install -D -m 755 "$hook" /etc/NetworkManager/dispatcher.d/90-mennotech-issue-reload

mt_log "console: IPv4 address shown on the login prompt"
