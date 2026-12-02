#!/bin/bash
set -euo pipefail

device=$(xcrun simctl list devices available -j | jq -er '[.devices | to_entries[] | select(.key | contains(".tvOS-")) | .value[] | select(.name | contains("Apple TV"))][0].udid')
xcrun simctl bootstatus "$device" -b
certdir=$(mktemp -d)
# The private key is temporary and stays inside the runner.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -sha256 \
  -subj '/CN=localhost' -addext 'subjectAltName=DNS:localhost' \
  -addext 'extendedKeyUsage=serverAuth' -keyout "$certdir/key.pem" -out "$certdir/cert.pem"
xcrun simctl keychain "$device" add-root-cert "$certdir/cert.pem"
python3 Tests/FixtureServer/server.py "$certdir/cert.pem" "$certdir/key.pem" &
station_pid=$!
trap 'kill "$station_pid" 2>/dev/null || true; rm -rf "$certdir"' EXIT
curl --cacert "$certdir/cert.pem" --retry 5 --retry-connrefused --fail --silent https://localhost:18443/feed >/dev/null
xcodebuild test -project KoolTV.xcodeproj -scheme KoolTV -destination "id=$device" -parallel-testing-enabled NO -derivedDataPath build
