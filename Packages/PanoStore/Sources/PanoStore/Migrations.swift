import GRDB

/// The schema is defined here as raw SQL migrations, one per change, never edited once
/// shipped (docs/03-data-model.md). Migration identifiers are part of the contract with
/// every user's existing database.
enum Migrations {
    static func migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v1-schema") { db in
            try db.execute(
                sql: """
                    CREATE TABLE clip (
                        id               INTEGER PRIMARY KEY,
                        kind             TEXT NOT NULL,
                        content          TEXT,
                        byte_size        INTEGER NOT NULL,
                        content_hash     TEXT NOT NULL,
                        source_bundle_id TEXT,
                        source_name      TEXT,
                        language         TEXT,
                        ocr_text         TEXT,
                        is_pinned        INTEGER NOT NULL DEFAULT 0,
                        is_masked        INTEGER NOT NULL DEFAULT 0,
                        sensitivity      TEXT NOT NULL DEFAULT 'none',
                        copy_count       INTEGER NOT NULL DEFAULT 1,
                        created_at       REAL NOT NULL,
                        last_seen_at     REAL NOT NULL,
                        expires_at       REAL
                    );

                    CREATE TABLE clip_content (
                        clip_id   INTEGER NOT NULL REFERENCES clip(id) ON DELETE CASCADE,
                        position  INTEGER NOT NULL,
                        uti       TEXT NOT NULL,
                        data      BLOB,
                        blob_path TEXT,
                        byte_size INTEGER NOT NULL,
                        PRIMARY KEY (clip_id, position)
                    );

                    CREATE INDEX idx_content_blob ON clip_content(blob_path) WHERE blob_path IS NOT NULL;
                    CREATE UNIQUE INDEX idx_clip_hash ON clip(content_hash);
                    CREATE INDEX idx_clip_last_seen ON clip(last_seen_at DESC);
                    CREATE INDEX idx_clip_source    ON clip(source_bundle_id, last_seen_at DESC);
                    CREATE INDEX idx_clip_kind      ON clip(kind, last_seen_at DESC);
                    CREATE INDEX idx_clip_expiry    ON clip(expires_at) WHERE expires_at IS NOT NULL;
                    CREATE INDEX idx_clip_pinned    ON clip(is_pinned, last_seen_at DESC) WHERE is_pinned = 1;

                    CREATE VIRTUAL TABLE clip_fts USING fts5(
                        content,
                        ocr_text,
                        content = 'clip',
                        content_rowid = 'id',
                        tokenize = 'unicode61 remove_diacritics 2'
                    );

                    CREATE TRIGGER clip_ai AFTER INSERT ON clip BEGIN
                        INSERT INTO clip_fts(rowid, content, ocr_text)
                        VALUES (new.id, new.content, new.ocr_text);
                    END;
                    CREATE TRIGGER clip_ad AFTER DELETE ON clip BEGIN
                        INSERT INTO clip_fts(clip_fts, rowid, content, ocr_text)
                        VALUES ('delete', old.id, old.content, old.ocr_text);
                    END;
                    CREATE TRIGGER clip_au AFTER UPDATE ON clip BEGIN
                        INSERT INTO clip_fts(clip_fts, rowid, content, ocr_text)
                        VALUES ('delete', old.id, old.content, old.ocr_text);
                        INSERT INTO clip_fts(rowid, content, ocr_text)
                        VALUES (new.id, new.content, new.ocr_text);
                    END;

                    CREATE TABLE pinboard (
                        id         INTEGER PRIMARY KEY,
                        name       TEXT NOT NULL,
                        colour     TEXT NOT NULL,
                        icon       TEXT,
                        sort_order INTEGER NOT NULL
                    );

                    CREATE TABLE pinboard_clip (
                        pinboard_id INTEGER NOT NULL REFERENCES pinboard(id) ON DELETE CASCADE,
                        clip_id     INTEGER NOT NULL REFERENCES clip(id) ON DELETE CASCADE,
                        sort_order  INTEGER NOT NULL,
                        PRIMARY KEY (pinboard_id, clip_id)
                    );

                    CREATE TABLE excluded_app (
                        bundle_id      TEXT PRIMARY KEY,
                        display_name   TEXT NOT NULL,
                        excluded_kinds TEXT
                    );
                    """
            )
        }

        migrator.registerMigration("v1.1-indexes") { db in
            try db.execute(
                sql: "CREATE INDEX IF NOT EXISTS idx_clip_pinned_last_seen ON clip(is_pinned DESC, last_seen_at DESC)"
            )
        }

        migrator.registerMigration("v1.2-scope-fts-update-trigger") { db in
            try db.execute(
                sql: """
                    DROP TRIGGER IF EXISTS clip_au;
                    CREATE TRIGGER clip_au AFTER UPDATE OF content, ocr_text ON clip BEGIN
                        INSERT INTO clip_fts(clip_fts, rowid, content, ocr_text)
                        VALUES ('delete', old.id, old.content, old.ocr_text);
                        INSERT INTO clip_fts(rowid, content, ocr_text)
                        VALUES (new.id, new.content, new.ocr_text);
                    END;
                    """
            )
        }

        migrator.registerMigration("v1.2-filtered-search-indexes") { db in
            try db.execute(
                sql: """
                    CREATE INDEX IF NOT EXISTS idx_clip_source_pinned_last_seen
                        ON clip(source_bundle_id, is_pinned DESC, last_seen_at DESC);
                    CREATE INDEX IF NOT EXISTS idx_clip_kind_pinned_last_seen
                        ON clip(kind, is_pinned DESC, last_seen_at DESC);
                    """
            )
        }

        migrator.registerMigration("v1.2-source-app-summary") { db in
            try db.execute(
                sql: """
                    CREATE TABLE source_app_summary (
                        source_bundle_id TEXT PRIMARY KEY,
                        source_name      TEXT,
                        clip_count       INTEGER NOT NULL,
                        last_seen_at     REAL NOT NULL
                    );

                    CREATE INDEX idx_source_app_summary_last_seen
                        ON source_app_summary(last_seen_at DESC);

                    INSERT INTO source_app_summary (source_bundle_id, source_name, clip_count, last_seen_at)
                    SELECT source_bundle_id, MAX(source_name), COUNT(*), MAX(last_seen_at)
                    FROM clip
                    WHERE source_bundle_id IS NOT NULL
                    GROUP BY source_bundle_id;

                    CREATE TRIGGER clip_source_summary_ai
                    AFTER INSERT ON clip
                    WHEN new.source_bundle_id IS NOT NULL
                    BEGIN
                        INSERT INTO source_app_summary (source_bundle_id, source_name, clip_count, last_seen_at)
                        VALUES (new.source_bundle_id, new.source_name, 1, new.last_seen_at)
                        ON CONFLICT(source_bundle_id) DO UPDATE SET
                            source_name  = COALESCE(excluded.source_name, source_app_summary.source_name),
                            clip_count   = source_app_summary.clip_count + 1,
                            last_seen_at = MAX(source_app_summary.last_seen_at, excluded.last_seen_at);
                    END;

                    CREATE TRIGGER clip_source_summary_au
                    AFTER UPDATE OF last_seen_at, source_name ON clip
                    WHEN new.source_bundle_id IS NOT NULL
                    BEGIN
                        UPDATE source_app_summary
                        SET source_name = COALESCE(new.source_name, source_name),
                            last_seen_at = CASE
                                WHEN new.last_seen_at >= last_seen_at THEN new.last_seen_at
                                WHEN old.last_seen_at >= last_seen_at THEN (
                                    SELECT last_seen_at FROM clip
                                    WHERE source_bundle_id = new.source_bundle_id
                                    ORDER BY last_seen_at DESC
                                    LIMIT 1
                                )
                                ELSE last_seen_at
                            END
                        WHERE source_bundle_id = new.source_bundle_id;
                    END;

                    CREATE TRIGGER clip_source_summary_ad
                    AFTER DELETE ON clip
                    WHEN old.source_bundle_id IS NOT NULL
                    BEGIN
                        DELETE FROM source_app_summary
                        WHERE source_bundle_id = old.source_bundle_id AND clip_count <= 1;

                        UPDATE source_app_summary
                        SET clip_count = clip_count - 1,
                            last_seen_at = CASE
                                WHEN old.last_seen_at >= last_seen_at THEN COALESCE(
                                    (
                                        SELECT last_seen_at FROM clip
                                        WHERE source_bundle_id = old.source_bundle_id
                                        ORDER BY last_seen_at DESC
                                        LIMIT 1
                                    ),
                                    last_seen_at
                                )
                                ELSE last_seen_at
                            END
                        WHERE source_bundle_id = old.source_bundle_id;
                    END;
                    """
            )
        }

        migrator.registerMigration("v1.2-exclude-masked-fts") { db in
            try db.execute(
                sql: """
                    INSERT INTO clip_fts(clip_fts, rowid, content, ocr_text)
                    SELECT 'delete', id, content, ocr_text FROM clip WHERE is_masked = 1;

                    DROP TRIGGER IF EXISTS clip_ai;
                    DROP TRIGGER IF EXISTS clip_ad;
                    DROP TRIGGER IF EXISTS clip_au;

                    CREATE TRIGGER clip_ai AFTER INSERT ON clip WHEN new.is_masked = 0 BEGIN
                        INSERT INTO clip_fts(rowid, content, ocr_text)
                        VALUES (new.id, new.content, new.ocr_text);
                    END;
                    CREATE TRIGGER clip_ad AFTER DELETE ON clip WHEN old.is_masked = 0 BEGIN
                        INSERT INTO clip_fts(clip_fts, rowid, content, ocr_text)
                        VALUES ('delete', old.id, old.content, old.ocr_text);
                    END;
                    CREATE TRIGGER clip_au AFTER UPDATE OF content, ocr_text ON clip WHEN new.is_masked = 0 BEGIN
                        INSERT INTO clip_fts(clip_fts, rowid, content, ocr_text)
                        VALUES ('delete', old.id, old.content, old.ocr_text);
                        INSERT INTO clip_fts(rowid, content, ocr_text)
                        VALUES (new.id, new.content, new.ocr_text);
                    END;
                    """
            )
        }

        return migrator
    }
}
