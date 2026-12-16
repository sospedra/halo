import GRDB

/// The seven tables of the store. A new version of the schema is a new migration, never an edit of one.
enum Schema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1", migrate: createTables)
        return migrator
    }

    private static func createTables(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE events (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                id TEXT NOT NULL UNIQUE,
                at REAL NOT NULL,
                provider TEXT NOT NULL,
                subject TEXT NOT NULL,
                kind TEXT NOT NULL,
                payload BLOB NOT NULL
            );
            CREATE INDEX events_by_time ON events(at);
            CREATE INDEX events_by_subject ON events(subject, at);

            CREATE TABLE snapshots (
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                at REAL NOT NULL,
                through INTEGER NOT NULL,
                world BLOB NOT NULL
            );
            CREATE INDEX snapshots_by_time ON snapshots(at);

            CREATE TABLE nodes (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                provider TEXT NOT NULL,
                owner TEXT,
                project TEXT NOT NULL,
                name TEXT NOT NULL,
                since REAL NOT NULL,
                node BLOB NOT NULL
            );

            CREATE TABLE edges (
                id TEXT PRIMARY KEY,
                source TEXT NOT NULL,
                target TEXT NOT NULL,
                kind TEXT NOT NULL,
                last_at REAL NOT NULL,
                edge BLOB NOT NULL
            );

            CREATE TABLE usage_hourly (
                hour INTEGER NOT NULL,
                node TEXT NOT NULL,
                model TEXT NOT NULL,
                input INTEGER NOT NULL,
                output INTEGER NOT NULL,
                cache_read INTEGER NOT NULL,
                cache_write INTEGER NOT NULL,
                cost TEXT,
                PRIMARY KEY (hour, node, model)
            ) WITHOUT ROWID;

            CREATE TABLE offsets (
                path TEXT PRIMARY KEY,
                inode INTEGER NOT NULL,
                position INTEGER NOT NULL
            );

            CREATE TABLE settings (
                key TEXT PRIMARY KEY,
                value BLOB NOT NULL
            );
            """)
    }
}
