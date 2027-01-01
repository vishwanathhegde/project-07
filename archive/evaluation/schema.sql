PRAGMA foreign_keys=ON;
CREATE TABLE IF NOT EXISTS instances(
 id TEXT PRIMARY KEY, course TEXT NOT NULL, manifest TEXT NOT NULL,
 created TEXT DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS definitions(
 instance TEXT REFERENCES instances, sid TEXT, data TEXT NOT NULL, PRIMARY KEY(instance,sid));
CREATE TABLE IF NOT EXISTS attempts(
 id INTEGER PRIMARY KEY, instance TEXT REFERENCES instances, student TEXT, number INTEGER,
 nonce TEXT UNIQUE NOT NULL, archived TEXT, created TEXT DEFAULT CURRENT_TIMESTAMP,
 UNIQUE(instance,student,number));
CREATE TABLE IF NOT EXISTS events(
 id INTEGER PRIMARY KEY, attempt INTEGER REFERENCES attempts, sid TEXT, state TEXT,
 created TEXT DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS runs(
 id INTEGER PRIMARY KEY, attempt INTEGER REFERENCES attempts, sid TEXT, mode TEXT,
 result TEXT, observation TEXT, duration_ms REAL, version TEXT, created TEXT DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS evidence(
 id INTEGER PRIMARY KEY, attempt INTEGER REFERENCES attempts, sid TEXT, answers TEXT,
 created TEXT DEFAULT CURRENT_TIMESTAMP, UNIQUE(attempt,sid,answers));
CREATE TABLE IF NOT EXISTS reviews(
 id INTEGER PRIMARY KEY, evidence_id INTEGER REFERENCES evidence, outcome TEXT, points INTEGER,
 rubric TEXT, feedback TEXT, created TEXT DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE IF NOT EXISTS receipts(
 attempt INTEGER REFERENCES attempts, sid TEXT, marker TEXT UNIQUE,
 created TEXT DEFAULT CURRENT_TIMESTAMP, verified TEXT, PRIMARY KEY(attempt,sid));
CREATE TABLE IF NOT EXISTS resets(
 id INTEGER PRIMARY KEY, instance TEXT REFERENCES instances, attempt INTEGER REFERENCES attempts,
 scope TEXT, status TEXT, details TEXT, duration_ms REAL, created TEXT DEFAULT CURRENT_TIMESTAMP);
CREATE INDEX IF NOT EXISTS history ON events(attempt,sid,id);
PRAGMA user_version=1;
