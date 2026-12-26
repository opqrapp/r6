-- New invitees start with the current document, including its sequence IDs.
ALTER TABLE rows ADD COLUMN crdt TEXT;
CREATE TABLE projections (
    id TEXT PRIMARY KEY,
    document TEXT NOT NULL REFERENCES entries(id)
) STRICT;
CREATE INDEX document_projections ON projections(document);

-- Original events never leave the source workspace. A projection stores a
-- snapshot at sequence 1 and the submitter's exact request for retry. All
-- other events are filtered from the source on read, indexed by source_seq.
CREATE TABLE projected_events (
    workspace TEXT NOT NULL REFERENCES projections(id) ON DELETE CASCADE,
    seq INTEGER NOT NULL CHECK(seq>0),
    source_seq INTEGER NOT NULL REFERENCES events(seq),
    body TEXT,
    PRIMARY KEY(workspace, seq),
    UNIQUE(workspace, source_seq),
    CHECK(seq>1 OR body IS NOT NULL)
) STRICT;
-- Files linked by UUID may be retained when a row is split, moved or
-- restored. Only SHA-256 references are valid on the asset download route.
CREATE TABLE projected_references (
    workspace TEXT NOT NULL REFERENCES projections(id) ON DELETE CASCADE,
    reference TEXT NOT NULL,
    PRIMARY KEY(workspace, reference)
) STRICT;
PRAGMA user_version=2;
