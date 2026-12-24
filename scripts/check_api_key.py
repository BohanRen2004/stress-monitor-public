"""Checks the App Store Connect API key before a Mac is spent on signing.

Reads APPLE_TEAM_ID, ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 from the
environment, signs a short-lived token and asks Apple for the bundle ID list.
Prints what is wrong, never the values.
"""

import base64
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

APP_ID = "io.github.bohanren2004.stressmonitor"


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def raw_signature(der: bytes) -> bytes:
    """ECDSA signature from openssl's DER form to the 64 bytes a JWT uses."""
    r_length = der[3]
    r = der[4:4 + r_length]
    s = der[4 + r_length + 2:]
    return b"".join(int.from_bytes(n, "big").to_bytes(32, "big") for n in (r, s))


def main() -> None:
    env = {n: os.environ.get(n, "") for n in ("APPLE_TEAM_ID", "ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
    problems = [f"{n} is not set" for n, v in env.items() if not v]
    for name, pattern in (
        ("APPLE_TEAM_ID", r"[A-Z0-9]{10}"),
        ("ASC_KEY_ID", r"[A-Z0-9]{10}"),
        ("ASC_ISSUER_ID", r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"),
    ):
        if env[name] and not re.fullmatch(pattern, env[name]):
            problems.append(f"{name} does not look right (extra spaces or a missing character?)")
    pem = env["ASC_KEY_P8"].strip()
    if pem and not (pem.startswith("-----BEGIN PRIVATE KEY-----") and pem.endswith("-----END PRIVATE KEY-----")):
        problems.append("ASC_KEY_P8 is not the full text of the .p8 file, from its BEGIN line to its END line")
    if problems:
        fail(problems)

    now = int(time.time())
    header = {"alg": "ES256", "kid": env["ASC_KEY_ID"], "typ": "JWT"}
    claims = {"iss": env["ASC_ISSUER_ID"], "iat": now, "exp": now + 300, "aud": "appstoreconnect-v1"}
    message = b64(json.dumps(header).encode()) + "." + b64(json.dumps(claims).encode())
    with tempfile.NamedTemporaryFile() as key:
        key.write(pem.encode() + b"\n")
        key.flush()
        signed = subprocess.run(
            ["openssl", "dgst", "-sha256", "-sign", key.name], input=message.encode(), capture_output=True
        )
    if signed.returncode != 0:
        fail(["ASC_KEY_P8 has the right first and last lines, but the text between them is damaged"])
    token = message + "." + b64(raw_signature(signed.stdout))

    request = urllib.request.Request(
        "https://api.appstoreconnect.apple.com/v1/bundleIds?limit=200", headers={"Authorization": f"Bearer {token}"}
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            print(f"Apple accepted the key (HTTP {response.status}).")
            registered = {b["attributes"]["identifier"] for b in json.load(response)["data"]}
        ours = sorted(i for i in registered if i.startswith(APP_ID))
        print("Registered bundle IDs of this app: " + (", ".join(ours) or "none yet"))
        if "\r" in env["ASC_KEY_P8"]:
            print("ASC_KEY_P8 has Windows line ends; the workflow removes them.")
    except urllib.error.HTTPError as error:
        body = json.loads(error.read() or b"{}")
        codes = [e.get("code", "?") for e in body.get("errors", [])]
        fail([f"Apple refused the key: HTTP {error.code} {', '.join(codes)}"])


def fail(problems: list[str]) -> None:
    for problem in problems:
        print(f"::error::{problem}")
    sys.exit(1)


if __name__ == "__main__":
    main()
