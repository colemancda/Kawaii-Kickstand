#!/bin/bash
# Run the iOS driving code with the macOS RealityKit renderer and desktop image/color types.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../KawaiiKickstand.swiftpm"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
for source in GameModel RaceWorld Items Rules ReferenceDrive ReferenceDrift Garage Track TrackBundle RaceAudio ControllerInput DriftTrail CastleWaterfall; do
    sed 's/^import UIKit$/import AppKit/' "$app/$source.swift" > "$scratch/$source.swift"
done
cat > "$scratch/DesktopTypes.swift" <<'SWIFT'
import AppKit
typealias UIColor = NSColor
typealias UIImage = NSImage
extension NSImage {
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
SWIFT
# Isolate player handling from randomly rolled projectiles during the replay.
mkdir "$scratch/Tracks"
cp -R "$app/Tracks/meadow.swtrack" "$scratch/Tracks/"
python3 - "$scratch/Tracks/meadow.swtrack/track.json" <<'PYTHON'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
track = json.loads(path.read_text())
track["itemBoxes"] = []
path.write_text(json.dumps(track))
PYTHON
for asset in "$app"/Resources/*; do ln -s "$asset" "$scratch/"; done
xcrun swiftc -parse-as-library "$here/Replay.swift" "$scratch"/*.swift -o "$scratch/replay"
"$scratch/replay"
