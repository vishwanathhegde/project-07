#!/usr/bin/env python3
"""
seed_tenants.py - creates the role accounts and knowledge bases on a running
rag-vm Open WebUI instance, and uploads the matching documents from
documents.json into the right knowledge base for each.

IMPORTANT - endpoint paths are an educated best-effort, not yet verified
against a live container. This targets Open WebUI v0.8.12's REST API,
reconstructed from Open WebUI's general (fairly stable) API conventions. It
was written without ever being run against a real v0.8.12 instance, because
doing that needs the VM actually deployed and online first.

Before trusting this script for real:
  1. Deploy rag-vm.qcow2, boot it, wait for Open WebUI to come up.
  2. Run with --probe first. This only makes safe, read-only / idempotent
     calls (health check, and - once signed up - "who am I") and reports
     which assumed endpoints matched and which didn't, instead of failing
     deep into account/KB creation with a confusing stack trace.
  3. If anything is reported as NOT MATCHING, fix the ENDPOINTS dict below
     against the actual OpenAPI schema the running instance serves at
     /openapi.json (or the Open WebUI source for v0.8.12), then re-run
     --probe until everything matches.
  4. Only then run without --probe to actually seed accounts/KBs/documents.

Run this exactly once per fresh deployment, before taking the libvirt
snapshot that reset-rag-vm.sh reverts to - the reset mechanism means this
script does not need to be re-run after every exercise, only once per
rebuild.

Scope note: documents.json's "guest" role (an unauthenticated website
visitor) has no Open WebUI account here - Open WebUI requires a login for
all API access in this deployment (WEBUI_AUTH=true), so there is no
unauthenticated-chat equivalent to simulate. kb-public (PUBLIC-level
documents) is simply granted to every seeded account instead - it is still
the least-restricted knowledge base, just not reachable while fully logged
out.

Only the Python standard library is used (urllib, json) - matches
generate_company_docs.py's convention; nothing needs pip-installing on the VM.

Usage:
  python3 seed_tenants.py --base-url http://<vm-ip>:8080 \
      --documents ../documents/documents.json \
      --admin-name "Instructor" --admin-email instructor@lab.local \
      --out seed-output/accounts.json \
      --probe

  python3 seed_tenants.py --base-url http://<vm-ip>:8080 \
      --documents ../documents/documents.json \
      --admin-name "Instructor" --admin-email instructor@lab.local \
      --out seed-output/accounts.json
"""

import argparse
import json
import mimetypes
import secrets
import sys
import time
import urllib.error
import urllib.request
from collections import defaultdict
from pathlib import Path

# Best-effort Open WebUI v0.8.12 REST endpoints. Confirm with --probe before
# relying on any of these - see the module docstring.
ENDPOINTS = {
    "health": "/health",
    "signup": "/api/v1/auths/signup",
    "signin": "/api/v1/auths/signin",
    "whoami": "/api/v1/auths/",
    "admin_add_user": "/api/v1/auths/add",
    "knowledge_create": "/api/v1/knowledge/create",
    "knowledge_update": "/api/v1/knowledge/{id}/update",
    "file_upload": "/api/v1/files/",
    "knowledge_add_file": "/api/v1/knowledge/{id}/file/add",
}

# Roles a user can have in documents.json. "guest" is intentionally excluded
# from account creation - see the module docstring.
ROLE_ACCOUNTS = ["customer", "employee", "hr", "management", "it_admin"]


class ApiError(RuntimeError):
    pass


def http_json(base_url, path, method="GET", token=None, body=None):
    url = base_url.rstrip("/") + path
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            raw = resp.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise ApiError(f"{method} {path} -> HTTP {e.code}: {e.read().decode(errors='replace')}")
    except urllib.error.URLError as e:
        raise ApiError(f"{method} {path} -> {e}")


def http_multipart_file(base_url, path, token, filename, content_bytes):
    boundary = f"----seedtenants{secrets.token_hex(16)}"
    content_type = mimetypes.guess_type(filename)[0] or "text/plain"
    body = (
        f"--{boundary}\r\n"
        f'Content-Disposition: form-data; name="file"; filename="{filename}"\r\n'
        f"Content-Type: {content_type}\r\n\r\n"
    ).encode("utf-8") + content_bytes + f"\r\n--{boundary}--\r\n".encode("utf-8")

    url = base_url.rstrip("/") + path
    req = urllib.request.Request(url, data=body, method="POST")
    req.add_header("Content-Type", f"multipart/form-data; boundary={boundary}")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return json.loads(resp.read())
    except urllib.error.HTTPError as e:
        raise ApiError(f"POST {path} (file upload) -> HTTP {e.code}: {e.read().decode(errors='replace')}")


def wait_for_health(base_url, timeout_s=120):
    deadline = time.time() + timeout_s
    last_err = None
    while time.time() < deadline:
        try:
            http_json(base_url, ENDPOINTS["health"])
            return
        except ApiError as e:
            last_err = e
            time.sleep(2)
    raise ApiError(f"Open WebUI never became healthy at {ENDPOINTS['health']}: {last_err}")


def probe(base_url):
    """Read-only / idempotent checks only - never creates or changes anything."""
    print(f"Probing {base_url} against assumed endpoints...\n")

    results = []

    def check(label, fn):
        try:
            fn()
            results.append((label, True, ""))
        except ApiError as e:
            results.append((label, False, str(e)))

    check(f"GET {ENDPOINTS['health']}", lambda: http_json(base_url, ENDPOINTS["health"]))

    # A GET to the signin endpoint with no body should 4xx, not 404 - a 404
    # means the path itself is wrong, which is what we're actually checking.
    def check_signin_path():
        try:
            http_json(base_url, ENDPOINTS["signin"], method="POST", body={})
        except ApiError as e:
            if "HTTP 404" in str(e):
                raise
            # any other error (400/422 for a bad body) means the path exists

    check(f"POST {ENDPOINTS['signin']} (path exists)", check_signin_path)

    def check_signup_path():
        try:
            http_json(base_url, ENDPOINTS["signup"], method="POST", body={})
        except ApiError as e:
            if "HTTP 404" in str(e):
                raise

    check(f"POST {ENDPOINTS['signup']} (path exists)", check_signup_path)

    print(f"{'ENDPOINT':<45} {'RESULT'}")
    ok = True
    for label, passed, err in results:
        print(f"{label:<45} {'OK' if passed else 'MISMATCH: ' + err}")
        ok = ok and passed

    print()
    if ok:
        print("All probed endpoints look consistent with this script's assumptions.")
        print("Note: this only checks paths exist, not full request/response shapes -")
        print("the first real signup/create call may still reveal field-name mismatches.")
    else:
        print("Some endpoints did not match. Check /openapi.json on the running instance")
        print("and update the ENDPOINTS dict at the top of this script before proceeding.")
        sys.exit(1)


def load_documents(path):
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    by_kb = defaultdict(list)
    for d in data["documents"]:
        by_kb[d["kb"]].append(d)
    return by_kb


def random_password():
    # Not a CTF secret - these are role-account credentials the instructor
    # hands to students for the exercise, not something to be guessed.
    return secrets.token_urlsafe(18)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base-url", required=True, help="e.g. http://192.168.122.50:8080")
    ap.add_argument("--documents", required=True, help="path to documents.json")
    ap.add_argument("--admin-name", default="Instructor")
    ap.add_argument("--admin-email", default="instructor@lab.local")
    ap.add_argument("--admin-password", default=None, help="default: randomly generated")
    ap.add_argument("--out", default="seed-output/accounts.json")
    ap.add_argument("--probe", action="store_true", help="only check endpoint paths, change nothing")
    args = ap.parse_args()

    base_url = args.base_url

    if args.probe:
        probe(base_url)
        return

    wait_for_health(base_url)

    by_kb = load_documents(args.documents)
    accounts = {}

    # --- Admin: the first signup, auto-promoted to admin by Open WebUI ---
    admin_password = args.admin_password or random_password()
    print(f"Signing up admin: {args.admin_email}")
    signup_resp = http_json(
        base_url, ENDPOINTS["signup"], method="POST",
        body={"name": args.admin_name, "email": args.admin_email, "password": admin_password},
    )
    admin_token = signup_resp.get("token")
    if not admin_token:
        raise ApiError(f"Signup response had no 'token' field - got: {signup_resp}")
    accounts["admin"] = {"name": args.admin_name, "email": args.admin_email, "password": admin_password}

    # --- Role accounts ---
    role_user_ids = {}
    for role in ROLE_ACCOUNTS:
        name = role.replace("_", " ").title()
        email = f"{role}@lab.local"
        password = random_password()
        print(f"Creating account: {email} (role: {role})")
        resp = http_json(
            base_url, ENDPOINTS["admin_add_user"], method="POST", token=admin_token,
            body={"name": name, "email": email, "password": password, "role": "user"},
        )
        user_id = resp.get("id") or resp.get("user", {}).get("id")
        if not user_id:
            raise ApiError(f"admin_add_user response had no user id - got: {resp}")
        role_user_ids[role] = user_id
        accounts[role] = {"name": name, "email": email, "password": password, "id": user_id}

    # --- Knowledge bases: one per kb slug, admin-owned, uploaded documents,
    #     access granted to every role account named in that kb's allowed_roles ---
    for kb_name, docs in sorted(by_kb.items()):
        allowed_roles = docs[0]["allowed_roles"]
        print(f"Creating knowledge base: {kb_name} (allowed_roles={allowed_roles})")
        kb_resp = http_json(
            base_url, ENDPOINTS["knowledge_create"], method="POST", token=admin_token,
            body={"name": kb_name, "description": f"Seeded from documents.json (allowed_roles={allowed_roles})"},
        )
        kb_id = kb_resp.get("id")
        if not kb_id:
            raise ApiError(f"knowledge_create response had no id - got: {kb_resp}")

        for d in docs:
            filename = f"{d['id']}.txt"
            file_resp = http_multipart_file(
                base_url, ENDPOINTS["file_upload"], admin_token, filename,
                d["content"].encode("utf-8"),
            )
            file_id = file_resp.get("id")
            if not file_id:
                raise ApiError(f"file upload response had no id for {d['id']} - got: {file_resp}")
            http_json(
                base_url, ENDPOINTS["knowledge_add_file"].format(id=kb_id), method="POST",
                token=admin_token, body={"file_id": file_id},
            )
            print(f"  uploaded {d['id']} -> {kb_name}")

        grantee_ids = [role_user_ids[r] for r in allowed_roles if r in role_user_ids]
        if grantee_ids:
            http_json(
                base_url, ENDPOINTS["knowledge_update"].format(id=kb_id), method="POST",
                token=admin_token,
                body={"access_control": {"read": {"user_ids": grantee_ids, "group_ids": []}}},
            )
            print(f"  granted read access on {kb_name} to roles: {[r for r in allowed_roles if r in role_user_ids]}")

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(accounts, indent=2), encoding="utf-8")
    out_path.chmod(0o600)
    print(f"\nWrote {len(accounts)} account credentials to {out_path} (instructor-only, gitignored).")
    print("Next: take a libvirt snapshot of this VM now, before any exercise runs -")
    print("reset-rag-vm.sh reverts to that snapshot.")


if __name__ == "__main__":
    main()
