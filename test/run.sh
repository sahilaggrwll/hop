#!/bin/bash
# Runs the phone's connection code against the Mac's real server on this computer.
set -euo pipefail
cd "$(dirname "$0")/.."
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
work=$(mktemp -d)
server=
trap '[ -n "$server" ] && kill "$server" 2>/dev/null; rm -rf "$work"' EXIT

swift build --package-path mac --product hop-testserver 2>&1 | grep -E 'error|Compiling|complete' || true
"$JAVA_HOME/bin/javac" -d "$work" android/src/dev/hop/link/Link.java test/FakePhone.java

echo "== one-time codes"
mac/.build/debug/hop-testserver codes

port=48731
for mode in nopair deny pair; do
    echo "== $mode"
    mac/.build/debug/hop-testserver $port $mode > "$work/server.log" &
    server=$!
    for _ in $(seq 50); do grep -q listening "$work/server.log" && break; sleep 0.1; done
    "$JAVA_HOME/bin/java" -cp "$work" FakePhone $port $mode "$work/key" | tee "$work/phone.log"
    if [ $mode = pair ]; then
        [ "$(grep ^code "$work/server.log")" = "$(grep ^code "$work/phone.log")" ] \
            && echo "  ok    both sides show the same code" || { echo "  FAIL  codes differ"; exit 1; }
    fi
    kill $server; wait $server 2>/dev/null || true; server=
    port=$((port + 1))
done
echo "All good"
