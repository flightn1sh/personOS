"""Create a new local Compose configuration without overwriting existing credentials."""
import os
import secrets
import sys
import zoneinfo

zone = zoneinfo.ZoneInfo(sys.argv[1] if len(sys.argv) > 1 else "UTC")
with os.fdopen(os.open(".env", os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
    f.write(f"PERSONOS_TIMEZONE={zone.key}\n")
    f.write(f"PERSONOS_TOKEN={secrets.token_hex(32)}\n")
    f.write(f"POSTGRES_PASSWORD={secrets.token_hex(32)}\n")
