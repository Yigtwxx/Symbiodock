#!/bin/bash
# Records a hook payload for the answer-from-island experiment. Never prints to stdout.
dir="${HOOK_PROBE_DIR:?}"
mkdir -p "$dir"
f="$dir/$(date +%s)-$$-$1.json"
cat > "$f"
echo "start $(date +%s) $$ $1" >> "$dir/events.log"
trap 'echo "killed $(date +%s) $$ $1" >> "$dir/events.log"; exit 0' TERM INT HUP
sleep "${HOOK_PROBE_SLEEP:-0}" & wait $!
echo "done $(date +%s) $$ $1" >> "$dir/events.log"
