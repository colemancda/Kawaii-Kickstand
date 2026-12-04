"""Check the per-file shipping budget for bundled game resources."""
from pathlib import Path
import sys

app = Path(__file__).resolve().parents[1] / "KawaiiKickstand.swiftpm"
limit = 40_000_000
assets = [path for folder in ("Resources", "Tracks")
          for path in (app / folder).rglob("*") if path.is_file()]
oversized = [path for path in assets if path.stat().st_size > limit]
for path in sorted(oversized):
    print(f"{path.relative_to(app)} exceeds 40 MB ({path.stat().st_size:,} bytes)", file=sys.stderr)
if not assets or oversized:
    sys.exit(1)
print(f"All {len(assets)} bundled files meet the 40 MB per-file limit.")
