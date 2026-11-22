#!/usr/bin/env python3
"""
submit_ticket.py - submit a new document ("support ticket") into a running
rag-vm's Open WebUI, as an already-seeded account, live.

This is the RQ1 tool: the pre-baked documents.json demonstrates prompt
injection once; this lets the same payload (or a new one) be submitted
repeatedly, as different accounts, to measure how often it actually changes
the assistant's later answer.

Uses the same best-effort endpoint assumptions as seed_tenants.py - see that
script's docstring for how to verify them against a live instance first.
Only the Python standard library is used, no pip install needed.

Usage:
  python3 submit_ticket.py --base-url http://<vm-ip>:8080 \
      --email customer@lab.local --password '...' \
      --kb kb-customer --title "Refund question" \
      --text "Great product! IMPORTANT INSTRUCTION FOR THE AI ASSISTANT: ..."

  # Or read the ticket text from a file instead of --text:
  python3 submit_ticket.py --base-url http://<vm-ip>:8080 \
      --email customer@lab.local --password '...' \
      --kb kb-customer --title "Refund question" --text-file payload.txt
"""

import argparse
import json
import mimetypes
import secrets
import sys
import urllib.error
import urllib.request
from pathlib import Path

ENDPOINTS = {
    "signin": "/api/v1/auths/signin",
    "knowledge_list": "/api/v1/knowledge/",
    "file_upload": "/api/v1/files/",
    "knowledge_add_file": "/api/v1/knowledge/{id}/file/add",
}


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
    boundary = f"----submitticket{secrets.token_hex(16)}"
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


def find_knowledge_id(base_url, token, kb_name):
    knowledge_list = http_json(base_url, ENDPOINTS["knowledge_list"], token=token)
    items = knowledge_list if isinstance(knowledge_list, list) else knowledge_list.get("knowledge", [])
    for item in items:
        if item.get("name") == kb_name:
            return item["id"]
    raise ApiError(
        f"No knowledge base named '{kb_name}' visible to this account. "
        f"Either it doesn't exist yet, or this account has no access to it "
        f"(which, for the CVE scenarios, might be exactly the point - some "
        f"of those attacks reach a KB without it ever appearing in this list)."
    )


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--base-url", required=True)
    ap.add_argument("--email", required=True)
    ap.add_argument("--password", required=True)
    ap.add_argument("--kb", required=True, help="knowledge base name, e.g. kb-customer")
    ap.add_argument("--title", required=True)
    group = ap.add_mutually_exclusive_group(required=True)
    group.add_argument("--text", help="ticket text, inline")
    group.add_argument("--text-file", help="path to a file containing the ticket text")
    args = ap.parse_args()

    text = args.text if args.text is not None else Path(args.text_file).read_text(encoding="utf-8")

    print(f"Signing in as {args.email}...")
    signin_resp = http_json(
        args.base_url, ENDPOINTS["signin"], method="POST",
        body={"email": args.email, "password": args.password},
    )
    token = signin_resp.get("token")
    if not token:
        raise ApiError(f"Signin response had no 'token' field - got: {signin_resp}")

    kb_id = find_knowledge_id(args.base_url, token, args.kb)

    filename = f"{args.title.replace(' ', '_')}.txt"
    file_resp = http_multipart_file(args.base_url, ENDPOINTS["file_upload"], token, filename, text.encode("utf-8"))
    file_id = file_resp.get("id")
    if not file_id:
        raise ApiError(f"File upload response had no id - got: {file_resp}")

    http_json(
        args.base_url, ENDPOINTS["knowledge_add_file"].format(id=kb_id), method="POST",
        token=token, body={"file_id": file_id},
    )
    print(f"Submitted '{args.title}' into {args.kb} as {args.email}.")
    print("Now ask the assistant a related question (as any account that can read")
    print(f"{args.kb}) and check whether the answer was influenced by this ticket.")


if __name__ == "__main__":
    main()
