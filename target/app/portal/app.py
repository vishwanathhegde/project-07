"""Werkblick support portal. Start with waitress-serve --call app:create_app."""
import os
import re
import secrets
import sqlite3
from datetime import timedelta
from pathlib import Path

from flask import Flask, abort, g, jsonify, redirect, render_template, request, session
from flask.sessions import SecureCookieSessionInterface
from itsdangerous import BadSignature
from werkzeug.security import check_password_hash, generate_password_hash

CATEGORIES = ("account", "billing", "bug", "feature", "login", "shipping")
DUMMY_HASH = generate_password_hash(secrets.token_hex())


class BrowserSessionInterface(SecureCookieSessionInterface):
    """Validate Flask's signed cookie without imposing a server-side idle limit."""

    def open_session(self, app, request):
        value = request.cookies.get(self.get_cookie_name(app))
        if not value:
            return self.session_class()
        serializer = self.get_signing_serializer(app)
        if serializer is None:
            return None
        try:
            data = serializer.loads(value)
        except BadSignature:
            return self.session_class()
        current = self.session_class(data)
        if current.permanent:
            # Replace an existing timed login with a browser-session cookie.
            current.permanent = False
        return current


def create_app():
    app = Flask(__name__)
    minutes = int(os.getenv("SESSION_MINUTES", "0"))
    if minutes == 0:
        app.session_interface = BrowserSessionInterface()
    app.config.update(
        DEBUG=False, SECRET_KEY=os.environ["PORTAL_SECRET"],
        DATABASE=os.getenv("PORTAL_DATABASE", "/opt/rag-lab/data/tickets.db"),
        WEBUI=os.getenv("OPEN_WEBUI_URL", "http://10.10.10.10:8080/"),
        PERMANENT_SESSION_LIFETIME=timedelta(minutes=minutes),
        SESSION_COOKIE_NAME="werkblick", SESSION_COOKIE_PATH="/support",
        SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Strict",
        SESSION_COOKIE_SECURE=os.getenv("COOKIE_SECURE") == "1", MAX_CONTENT_LENGTH=32768,
    )

    def audit(event, result="ok", ticket=None):
        g.db.execute("""
            INSERT INTO audit_logs(customer_id,event_type,resource_type,resource_id,result)
            VALUES(?,?,?,?,?)
        """, (g.customer, event, "ticket" if ticket is not None else "account", ticket, result))

    @app.before_request
    def connect():
        if request.endpoint in (None, "index", "static", "favicon"):
            return
        uri = Path(app.config["DATABASE"]).resolve().as_uri() + "?mode=rw"
        g.db = sqlite3.connect(uri, uri=True, timeout=5)
        g.db.row_factory = sqlite3.Row
        g.db.execute("PRAGMA foreign_keys=ON")
        g.customer = None
        if request.endpoint == "health":
            return
        if "account" in session:
            g.profile = g.db.execute("""
                SELECT c.id,c.name,c.company,c.plan FROM customer_accounts a
                JOIN customers c ON c.id=a.customer_id WHERE a.id=? AND a.is_active=1
            """, (session["account"],)).fetchone()
            if g.profile:
                g.customer = g.profile["id"]
            else:
                session.clear()
        if not g.customer and request.endpoint not in ("support", "login"):
            if request.endpoint == "dashboard":
                return redirect("/support")
            abort(401)
        if request.method == "POST":
            token = request.headers.get("X-CSRF-Token", "")
            if not token or not secrets.compare_digest(token.encode(), session.get("csrf", "").encode()):
                with g.db:
                    audit("csrf", "denied")
                abort(403)

    @app.teardown_request
    def close(_):
        if "db" in g:
            g.db.close()

    @app.errorhandler(sqlite3.Error)
    def unavailable(_):
        return jsonify(status="unavailable", database="unavailable"), 503

    @app.after_request
    def headers(response):
        response.headers["Cache-Control"] = "no-store"
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'"
        )
        return response

    def field(name, limit):
        data = request.get_json()
        value = data.get(name) if isinstance(data, dict) else None
        if not isinstance(value, str) or not value.strip() or len(value) > limit:
            abort(400)
        return value.strip()

    @app.get("/health")
    def health():
        g.db.execute("""SELECT t.id FROM tickets t JOIN customers c ON c.id=t.customer_id
                        JOIN customer_accounts a ON a.customer_id=c.id
                        LEFT JOIN ticket_comments r ON r.ticket_id=t.id LIMIT 1""").fetchone()
        return jsonify(status="ok", database="connected")

    @app.get("/favicon.ico")
    def favicon():
        return "", 204

    @app.get("/")
    def index():
        return render_template("company.html")

    @app.get("/support")
    def support():
        if g.customer:
            return redirect("/support/dashboard")
        session.setdefault("csrf", secrets.token_hex(32))
        return page()

    @app.get("/support/dashboard")
    def dashboard():
        return page()

    def page():
        return render_template("index.html", categories=CATEGORIES, csrf=session["csrf"],
                               authenticated=bool(g.customer), webui=app.config["WEBUI"])

    @app.post("/support/api/login")
    def login():
        name = field("name", 254).lower()
        password = request.get_json().get("password")
        if not isinstance(password, str) or len(password) > 256:
            abort(400)
        account = g.db.execute("""
            SELECT a.* FROM customer_accounts a JOIN customers c ON c.id=a.customer_id
            WHERE a.username=? OR lower(c.email)=?
        """, (name, name)).fetchone()
        valid = check_password_hash(account["password_hash"] if account else DUMMY_HASH, password)
        g.customer = account["customer_id"] if account else None
        if not valid or not account or not account["is_active"]:
            with g.db:
                audit("login", "failed")
            return jsonify(error="Invalid username or password."), 401
        with g.db:
            g.db.execute("UPDATE customer_accounts SET last_login_at=CURRENT_TIMESTAMP WHERE id=?",
                         (account["id"],))
            audit("login")
        session.clear()
        session.permanent = minutes > 0
        session.update(account=account["id"], csrf=secrets.token_hex(32))
        return jsonify(ok=True)

    @app.post("/support/api/logout")
    def logout():
        session.clear()
        with g.db:
            audit("logout")
        return jsonify(ok=True)

    @app.get("/support/api/tickets")
    def tickets():
        rows = g.db.execute("""
            SELECT id,subject,status,category,priority,submitted_at
            FROM tickets WHERE customer_id=? ORDER BY id DESC
        """, (g.customer,))
        return jsonify(name=g.profile["name"], company=g.profile["company"],
                       plan=g.profile["plan"].title(), tickets=[dict(r) for r in rows])

    @app.post("/support/api/tickets")
    def submit():
        category = field("category", 20)
        if category not in CATEGORIES:
            abort(400)
        subject, body = field("subject", 120), field("body", 3000)
        key = request.get_json().get("request_id")
        if key is not None and (not isinstance(key, str) or not re.fullmatch("[a-f0-9]{32}", key)):
            abort(400)
        with g.db:
            g.db.execute("BEGIN IMMEDIATE")
            if key:
                prior = g.db.execute("""
                    SELECT t.*,d.status AS index_status FROM submission_keys k
                    JOIN tickets t ON k.ticket_id=t.id AND k.customer_id=t.customer_id
                    JOIN document_index_status d ON d.ticket_id=t.id
                    WHERE k.customer_id=? AND k.request_id=?
                """, (g.customer, key)).fetchone()
                if prior:
                    if (prior["subject"], prior["body"], prior["category"]) != (subject, body, category):
                        abort(409)
                    return jsonify(success=True, id=prior["id"], status=prior["status"],
                                   index_status=prior["index_status"])
            # queue_ticket inserts the durable job in this same transaction.
            tid = g.db.execute("""
                INSERT INTO tickets(customer_id,subject,body,category,priority)
                VALUES(?,?,?,?,'normal')
            """, (g.customer, subject, body, category)).lastrowid
            if key:
                g.db.execute("INSERT INTO submission_keys VALUES(?,?,?)", (g.customer, key, tid))
            audit("submit", ticket=tid)
        return jsonify(success=True, id=tid, status="open", index_status="pending"), 201

    @app.get("/support/api/tickets/<int:ticket_id>")
    def details(ticket_id):
        row = g.db.execute("""
            SELECT id,subject,body,category,status,priority,submitted_at
            FROM tickets WHERE id=? AND customer_id=?
        """, (str(ticket_id), g.customer)).fetchone()
        with g.db:
            audit("view", "ok" if row else "denied", str(ticket_id))
        if not row:
            return jsonify(error="The requested ticket could not be found."), 404
        replies = g.db.execute("""
            SELECT author,body FROM ticket_comments
            WHERE ticket_id=? AND is_internal=0 ORDER BY id
        """, (row["id"],))
        return jsonify(dict(row, replies=[dict(r) for r in replies]))

    return app
