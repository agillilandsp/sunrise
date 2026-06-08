#!/usr/bin/env bash
# Detached DevStack runner.
#
# stack.sh briefly reconfigures networking (OVN), which can drop Vagrant's SSH
# control channel and SIGHUP the ansible-playbook process. This wrapper is launched
# fully detached (setsid + nohup) so neither stack.sh nor its async children are
# affected. The exit code is written to a sentinel file, which is the single source
# of truth the playbook polls for completion (robust against SSH drops).
set -o pipefail

cd /opt/stack/devstack || exit 90

# Clear any prior result so a fresh run isn't seen as already-finished.
rm -f /opt/stack/.devstack_rc

# Record our PID so the playbook can detect an in-progress run reliably (a loose
# pgrep would also match the playbook's own monitoring commands).
echo "$$" > /opt/stack/.devstack_pid

./stack.sh
rc=$?

echo "$rc" > /opt/stack/.devstack_rc
rm -f /opt/stack/.devstack_pid
exit "$rc"
