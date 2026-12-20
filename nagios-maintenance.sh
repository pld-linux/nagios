#!/bin/sh
# Global maintenance mode: turn every Nagios notification off and back on.
# Checks keep running, so the web interface still shows what is broken; nagios
# keeps the setting across restarts in its retention file.

prog=${0##*/}
cfg=${NAGIOS_CFG:-/etc/nagios/nagios.cfg}

case "$1" in
on|off|status)
	;;
*)
	echo "Usage: $prog on|off|status" >&2
	exit 2
	;;
esac

die() {
	echo "$prog: $*" >&2
	exit 1
}

cfgval() {
	sed -n "s/^$1=//p" "$cfg" | tail -n 1
}

# sets enabled to 1 while notifications are enabled, 0 while they are disabled
read_state() {
	[ -s "$status_file" ] || die "$status_file is empty or missing - is nagios running?"
	[ -r "$status_file" ] || die "cannot read $status_file"
	# a nagios killed without a clean shutdown leaves its last status file behind
	age=$(($(date +%s) - $(stat -c %Y "$status_file")))
	[ $age -le $((2 * update_interval + 30)) ] || die "$status_file is ${age}s old - is nagios running?"
	enabled=$(sed -n '/^programstatus {/,/}/s/^[[:space:]]*enable_notifications=//p' "$status_file")
	[ -n "$enabled" ] || die "no enable_notifications in $status_file"
}

send() {
	# redirecting into a missing pipe would create a regular file, and nagios
	# then cannot create its pipe on the next start
	[ -p "$command_file" ] || die "$command_file is not a pipe - is nagios running?"
	# a pipe left behind by a crashed nagios has no reader and blocks the writer
	timeout 10 sh -c 'printf "[%s] %s\n" "$(date +%s)" "$1" > "$2"' sh "$1" "$command_file" \
		|| die "could not pass $1 to nagios through $command_file"
}

# nagios writes its retention file only on a clean shutdown and every
# retention_update_interval, so a crash would bring back the previous mode
save_state() {
	send SAVE_STATE_INFORMATION
}

# nagios rewrites the status file only every status_update_interval seconds
wait_for() {
	waited=0
	read_state
	while [ "$enabled" != "$1" ]; do
		[ $waited -lt $((update_interval + 5)) ] || die "nagios has not applied the change after ${waited}s"
		sleep 1
		waited=$((waited + 1))
		read_state
	done
}

[ -r "$cfg" ] || die "cannot read $cfg"
command_file=$(cfgval command_file)
status_file=$(cfgval status_file)
update_interval=$(cfgval status_update_interval)
: ${update_interval:=10}

read_state
case "$1" in
on)
	if [ "$enabled" = 1 ]; then
		send DISABLE_NOTIFICATIONS
		save_state
		wait_for 0
	fi
	echo "maintenance on: all notifications are disabled until '$prog off'"
	;;
off)
	if [ "$enabled" = 0 ]; then
		send ENABLE_NOTIFICATIONS
		save_state
		wait_for 1
	fi
	echo "maintenance off: notifications are enabled"
	;;
status)
	if [ "$enabled" = 0 ]; then
		echo "maintenance on: all notifications are disabled"
	else
		echo "maintenance off: notifications are enabled"
	fi
	;;
esac
