import GRDB

enum CatalogueSchema {
    /// Raise this when the tables change. A catalogue with another version is downloaded again.
    static let version = 1

    static func create(in db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE info (printing_count INTEGER NOT NULL, source_date DATETIME NOT NULL);

            CREATE TABLE card_set (
                id INTEGER PRIMARY KEY,
                game TEXT NOT NULL,
                code TEXT NOT NULL COLLATE NOCASE,
                name TEXT NOT NULL,
                released_at TEXT NOT NULL,
                UNIQUE (game, code)
            );

            CREATE TABLE card (
                id INTEGER PRIMARY KEY,
                game TEXT NOT NULL,
                source_id TEXT NOT NULL,
                name TEXT NOT NULL COLLATE NOCASE,
                popularity INTEGER,
                facts TEXT NOT NULL,
                UNIQUE (game, source_id)
            );

            CREATE TABLE printing (
                id INTEGER PRIMARY KEY,
                source TEXT NOT NULL,
                source_id TEXT NOT NULL,
                card_id INTEGER NOT NULL REFERENCES card (id),
                set_id INTEGER NOT NULL REFERENCES card_set (id),
                collector_number TEXT NOT NULL COLLATE NOCASE,
                released_at TEXT NOT NULL,
                language TEXT NOT NULL,
                rarity TEXT NOT NULL,
                artist TEXT,
                finishes TEXT NOT NULL,
                images TEXT NOT NULL,
                UNIQUE (source, source_id)
            );

            CREATE TABLE price (
                printing_id INTEGER NOT NULL REFERENCES printing (id),
                finish TEXT NOT NULL,
                currency TEXT NOT NULL,
                cents INTEGER NOT NULL,
                source TEXT NOT NULL,
                date DATETIME NOT NULL,
                PRIMARY KEY (printing_id, finish, currency, source)
            ) WITHOUT ROWID;

            CREATE VIRTUAL TABLE card_search USING fts5 (
                name, other_names,
                tokenize = 'unicode61 remove_diacritics 2',
                prefix = '1 2 3'
            );
            """)
    }

    /// Built after the rows are in, which is faster than keeping them up to date.
    static func createIndexes(in db: Database) throws {
        try db.execute(sql: """
            CREATE INDEX printing_by_card ON printing (card_id, released_at DESC);
            CREATE INDEX printing_by_number ON printing (set_id, collector_number);
            CREATE INDEX card_by_name ON card (name);
            PRAGMA user_version = \(version);
            """)
    }
}
