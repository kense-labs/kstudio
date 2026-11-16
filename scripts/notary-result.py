#!/usr/bin/env python3
"""Parse notarytool JSON without depending on its whitespace or field order."""
import json
import sys
import uuid


def result(raw):
    value = json.loads(raw)
    if not isinstance(value, dict) or value.get("status") not in ("Accepted", "Invalid", "In Progress"):
        raise ValueError("missing or unknown notary status")
    identifier = str(uuid.UUID(value["id"]))
    return value["status"], identifier


if __name__ == "__main__":
    try:
        status, identifier = result(sys.stdin.read())
        print(status if sys.argv[1] == "status" else identifier)
    except (ValueError, KeyError, TypeError, IndexError) as error:
        sys.exit(f"invalid notarytool response: {error}")
