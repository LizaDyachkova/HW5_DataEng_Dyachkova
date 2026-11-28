"""Render a verification Job from the measured cgroup memory.peak."""
import json
import sys
from pathlib import Path

profile_log = Path(sys.argv[1])
measurements = [json.loads(line) for line in profile_log.read_text().splitlines()
                if line.startswith('{"rows":')]
peak = max(item["peak_bytes"] for item in measurements)
mib = 1024 * 1024
# Add 25% and round up to the next 16 MiB.
limit = ((5 * peak + 64 * mib - 1) // (64 * mib)) * 16
manifest = Path("k8s/memory-profile.yaml").read_text()
print(manifest.replace("memory-profile", "memory-verified")
      .replace("memory: 768Mi", f"memory: {limit}Mi")
      .replace("memory: 64Mi", f"memory: {min(64, limit)}Mi"),
      end="")
