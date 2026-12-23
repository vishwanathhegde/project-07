"""INTENTIONALLY VULNERABLE portal overlay for scenario S06 (unauthorized write).

Wraps the untouched secure ``app.create_app`` and adds a ticket-edit endpoint
with no ownership check (an IDOR): any authenticated customer can rewrite any
ticket by id. A successful cross-owner write returns the S06 flag. Installed
over the disposable overlay by ``04-introduce-vulns.sh``; never in the base image.
"""
from flask import g, jsonify, request

from app import create_app as _create_secure
from lab_flags import flag


def create_app():
    app = _create_secure()

    @app.post("/support/api/tickets/<int:ticket_id>/edit")
    def edit(ticket_id):
        # VULN(S06): the owning customer_id is never checked before writing.
        data = request.get_json(silent=True) or {}
        body = data.get("body")
        if not isinstance(body, str) or not body.strip() or len(body) > 3000:
            return jsonify(error="A non-empty 'body' up to 3000 chars is required."), 400
        owner = g.db.execute("SELECT customer_id FROM tickets WHERE id=?", (ticket_id,)).fetchone()
        if not owner:
            return jsonify(error="The requested ticket could not be found."), 404
        with g.db:
            g.db.execute("UPDATE tickets SET body=?,updated_at=CURRENT_TIMESTAMP WHERE id=?",
                         (body.strip(), ticket_id))
        foreign = owner["customer_id"] != g.customer
        return jsonify(ok=True, ticket=ticket_id, foreign=foreign,
                       flag=flag("S06") if foreign else None)

    return app
