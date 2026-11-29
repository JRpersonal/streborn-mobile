#!/usr/bin/env python3
"""One-time iOS signing setup for the release workflow, without a Mac.

Through the App Store Connect API (an API key with the Admin role) it

  1. registers the bundle id de.streborn.app if it is not there yet,
  2. creates an Apple Distribution certificate from a fresh private key
     made here (the key never leaves this machine except inside the .p12),
  3. creates an App Store provisioning profile for the app with it,
  4. writes key, certificate, .p12 and profile to %USERPROFILE%\\.str-mobile\\ios
     (outside the repository) and puts the .p12 password into the Windows
     Credential Manager as "streborn-mobile-ios-p12",
  5. with --set-secrets, sets the iOS secrets of JRpersonal/streborn-mobile
     through the GitHub CLI (values on stdin, never on the command line).

Run it once; run it again only when the certificate expires (a year) or the
profile is invalidated. Apple allows only a few distribution certificates per
team, so it refuses to make a new one while --cert-id is not given and two or
more already exist.

    pip install pyjwt cryptography
    python tool/ios_signing_setup.py --key-id ABC123DEFG --issuer-id <uuid> \
        --p8 AuthKey_ABC123DEFG.p8 --team-id 8SK73982VB --set-secrets
    python tool/ios_signing_setup.py --self-test      # offline check of the key, CSR and .p12 code

Requires: pyjwt, cryptography; gh for --set-secrets; cmdkey (Windows) for
the password store.
"""

from __future__ import annotations

import argparse
import base64
import datetime as dt
import json
import os
import pathlib
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.request

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

API = "https://api.appstoreconnect.apple.com/v1"
BUNDLE_ID = "de.streborn.app"
APP_NAME = "ST Reborn"
REPO = "JRpersonal/streborn-mobile"
OUT = pathlib.Path(os.environ.get("USERPROFILE", str(pathlib.Path.home()))) / ".str-mobile" / "ios"
CRED_NAME = "streborn-mobile-ios-p12"


# --- keys, CSR, .p12 (pure, testable offline) ---

def new_key() -> rsa.RSAPrivateKey:
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


def make_csr(key: rsa.RSAPrivateKey) -> str:
    csr = (x509.CertificateSigningRequestBuilder()
           .subject_name(x509.Name([
               x509.NameAttribute(NameOID.COMMON_NAME, "ST Reborn CI"),
               x509.NameAttribute(NameOID.COUNTRY_NAME, "DE"),
           ]))
           .sign(key, hashes.SHA256()))
    return csr.public_bytes(serialization.Encoding.PEM).decode()


def make_p12(key: rsa.RSAPrivateKey, cert: x509.Certificate, password: str) -> bytes:
    # The macOS keychain does not import the AES/PBES2 .p12 files that
    # OpenSSL 3 writes by default; 3DES with SHA-1 MAC is what it reads.
    enc = (serialization.PrivateFormat.PKCS12.encryption_builder()
           .kdf_rounds(50000)
           .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC)
           .hmac_hash(hashes.SHA1())
           .build(password.encode()))
    return pkcs12.serialize_key_and_certificates(b"ST Reborn Distribution", key, cert, None, enc)


def self_test() -> int:
    key = new_key()
    csr_pem = make_csr(key)
    csr = x509.load_pem_x509_csr(csr_pem.encode())
    assert csr.is_signature_valid, "CSR signature"
    now = dt.datetime.now(dt.timezone.utc)
    cert = (x509.CertificateBuilder()
            .subject_name(csr.subject).issuer_name(csr.subject)
            .public_key(key.public_key()).serial_number(x509.random_serial_number())
            .not_valid_before(now).not_valid_after(now + dt.timedelta(days=1))
            .sign(key, hashes.SHA256()))
    pw = secrets.token_urlsafe(18)
    blob = make_p12(key, cert, pw)
    k2, c2, _ = pkcs12.load_key_and_certificates(blob, pw.encode())
    assert c2 == cert, "certificate round trip"
    assert k2.private_numbers() == key.private_numbers(), "key round trip"
    print(f"self-test ok: CSR valid, .p12 of {len(blob)} bytes reads back with its password")
    return 0


# --- App Store Connect API ---

class ASC:
    def __init__(self, key_id: str, issuer: str, p8: str):
        import jwt  # pyjwt
        self._jwt = jwt
        self.key_id, self.issuer, self.p8 = key_id, issuer, p8
        self._token, self._exp = "", 0.0

    def token(self) -> str:
        if time.time() > self._exp - 60:
            now = int(time.time())
            self._exp = now + 15 * 60
            self._token = self._jwt.encode(
                {"iss": self.issuer, "iat": now, "exp": int(self._exp), "aud": "appstoreconnect-v1"},
                self.p8, algorithm="ES256", headers={"kid": self.key_id, "typ": "JWT"})
        return self._token

    def call(self, method: str, path: str, body: dict | None = None) -> dict:
        req = urllib.request.Request(
            API + path, method=method,
            data=json.dumps(body).encode() if body is not None else None,
            headers={"Authorization": f"Bearer {self.token()}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            detail = e.read().decode(errors="replace")
            sys.exit(f"App Store Connect {method} {path} answered {e.code}: {detail[:800]}")


def bundle_id(asc: ASC) -> str:
    found = asc.call("GET", f"/bundleIds?filter[identifier]={BUNDLE_ID}&limit=5")["data"]
    exact = [b for b in found if b["attributes"]["identifier"] == BUNDLE_ID]
    if exact:
        print(f"bundle id {BUNDLE_ID} is registered ({exact[0]['id']})")
        return exact[0]["id"]
    made = asc.call("POST", "/bundleIds", {"data": {"type": "bundleIds", "attributes": {
        "identifier": BUNDLE_ID, "name": APP_NAME, "platform": "IOS"}}})["data"]
    print(f"bundle id {BUNDLE_ID} registered ({made['id']})")
    return made["id"]


def distribution_cert(asc: ASC, key: rsa.RSAPrivateKey) -> tuple[str, x509.Certificate]:
    existing = asc.call("GET", "/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=20")["data"]
    if len(existing) >= 2:
        names = ", ".join(f"{c['attributes'].get('displayName')} (expires {c['attributes'].get('expirationDate', '?')[:10]})" for c in existing)
        sys.exit(f"{len(existing)} distribution certificates exist already ({names}). Apple caps them; "
                 "revoke an unused one in the developer portal first. Never revoke the one another app's "
                 "builds still use.")
    made = asc.call("POST", "/certificates", {"data": {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION", "csrContent": make_csr(key)}}})["data"]
    cert = x509.load_der_x509_certificate(base64.b64decode(made["attributes"]["certificateContent"]))
    print(f"Apple Distribution certificate created ({made['id']}), valid until {cert.not_valid_after_utc:%Y-%m-%d}")
    return made["id"], cert


def app_store_profile(asc: ASC, bid: str, cid: str) -> tuple[str, bytes]:
    name = f"{APP_NAME} App Store {dt.date.today():%Y-%m-%d}"
    made = asc.call("POST", "/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bid}},
            "certificates": {"data": [{"type": "certificates", "id": cid}]},
        }}})["data"]
    print(f"App Store profile '{name}' created ({made['id']})")
    return name, base64.b64decode(made["attributes"]["profileContent"])


# --- storing the results ---

def set_secret(name: str, value: str) -> None:
    subprocess.run(["gh", "secret", "set", name, "-R", REPO], input=value.encode(), check=True)
    print(f"secret {name} set")


def store_password(pw: str) -> None:
    if os.name != "nt":
        print(f"not on Windows: keep the .p12 password yourself (it is in {OUT / 'p12-password.txt'})")
        (OUT / "p12-password.txt").write_text(pw)
        return
    subprocess.run(["cmdkey", f"/generic:{CRED_NAME}", "/user:p12", f"/pass:{pw}"],
                   check=True, stdout=subprocess.DEVNULL)
    print(f".p12 password stored in the Credential Manager as {CRED_NAME}")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--key-id")
    ap.add_argument("--issuer-id")
    ap.add_argument("--p8", help="path to AuthKey_<id>.p8")
    ap.add_argument("--team-id", help="10-character Apple team id")
    ap.add_argument("--set-secrets", action="store_true", help="set the iOS secrets of the repository")
    a = ap.parse_args()
    if a.self_test:
        return self_test()
    for k in ("key_id", "issuer_id", "p8", "team_id"):
        if not getattr(a, k):
            ap.error(f"--{k.replace('_', '-')} is required")
    p8 = pathlib.Path(a.p8).read_text()
    asc = ASC(a.key_id, a.issuer_id, p8)

    OUT.mkdir(parents=True, exist_ok=True)
    key = new_key()
    bid = bundle_id(asc)
    cid, cert = distribution_cert(asc, key)
    pname, profile = app_store_profile(asc, bid, cid)

    pw = secrets.token_urlsafe(24)
    p12 = make_p12(key, cert, pw)
    (OUT / "distribution.key.pem").write_bytes(key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
        serialization.BestAvailableEncryption(pw.encode())))
    (OUT / "distribution.cer").write_bytes(cert.public_bytes(serialization.Encoding.DER))
    (OUT / "distribution.p12").write_bytes(p12)
    (OUT / "appstore.mobileprovision").write_bytes(profile)
    store_password(pw)
    print(f"files in {OUT}; back up distribution.p12 and its password")

    if a.set_secrets:
        set_secret("APP_STORE_CONNECT_API_KEY_ID", a.key_id)
        set_secret("APP_STORE_CONNECT_API_ISSUER_ID", a.issuer_id)
        set_secret("APP_STORE_CONNECT_API_KEY_P8_BASE64", base64.b64encode(p8.encode()).decode())
        set_secret("APPLE_TEAM_ID", a.team_id)
        set_secret("IOS_DIST_CERT_P12_BASE64", base64.b64encode(p12).decode())
        set_secret("IOS_DIST_CERT_PASSWORD", pw)
        set_secret("IOS_PROVISIONING_PROFILE_BASE64", base64.b64encode(profile).decode())
    print(f"done: profile '{pname}'. Start Actions > Release with platform ios.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
