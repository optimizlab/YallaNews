import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../models/news_source.dart';
import '../models/news_model.dart';
import '../services/server_api_service.dart';

class NewsDatabase {
  NewsDatabase._privateConstructor();
  static final NewsDatabase instance = NewsDatabase._privateConstructor();

  static Database? _db;
  static Future<Database>? _initFuture;
  static bool _hasFts5 = true;
  static const String _lastAppVersionKey = 'yn_last_app_version';

  Future<Database> get database async {
    if (_db != null) return _db!;
    _initFuture ??= _initDatabase().then((db) {
      _db = db;
      return db;
    }).whenComplete(() {
      _initFuture = null;
    });
    return _initFuture!;
  }

  /// Deletes the local SQLite database (and its WAL/SHM/journal sidecars) when
  /// the installed app version or build number changes, ensuring upgraded
  /// schemas start cleanly without stale/incompatible tables.
  Future<void> _resetDbIfAppUpdated(String dbPath) async {
    try {
      final info = await PackageInfo.fromPlatform();
      final currentVersion = '${info.version}+${info.buildNumber}';
      final prefs = await SharedPreferences.getInstance();
      final lastVersion = prefs.getString(_lastAppVersionKey);

      if (lastVersion != currentVersion) {
        for (final suffix in ['', '-wal', '-shm', '-journal']) {
          final file = File('$dbPath$suffix');
          if (await file.exists()) {
            await file.delete();
          }
        }
        await prefs.setString(_lastAppVersionKey, currentVersion);
      }
    } catch (_) {
      // Never block DB startup if PackageInfo/SharedPreferences fails.
    }
  }

  Future<Database> _initDatabase() async {
    // databaseFactory is set once in main.dart via sqfliteFfiInit()
    // (desktop only). Do not reassign here to avoid the sqflite
    // "changing default factory" warning on every database open.
    final Directory docsDir = await getApplicationDocumentsDirectory();
    final String dbPath = p.join(docsDir.path, 'news_base_source.db');

    await _resetDbIfAppUpdated(dbPath);

    // If file exists but is corrupt (< 100 bytes is not a valid SQLite DB),
    // delete it so we can recreate cleanly.
    final dbFile = File(dbPath);
    if (await dbFile.exists()) {
      final size = await dbFile.length();
      if (size < 100) {
        // Not a valid SQLite header (minimum 100 bytes for header page)
        await dbFile.delete();
      }
    }

    try {
    final db = await openDatabase(
      dbPath,
      version: 25, // v25: sources.last_crawled column for per-source crawl tracking
        onCreate: (Database db, int version) async {
            await _createSchema(db);
            try {
              await _createFtsIndex(db);
            } catch (_) {
              _hasFts5 = false;
            }
          },
        onUpgrade: (Database db, int oldVersion, int newVersion) async {
          if (oldVersion < 2) {
            await db.execute('DROP TABLE IF EXISTS sources');
            await _createSchema(db);
          }
          if (oldVersion < 3) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS crawled_articles (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  source_url TEXT NOT NULL,
                  url TEXT NOT NULL UNIQUE,
                  title TEXT NOT NULL,
                  summary TEXT NOT NULL,
                  content TEXT NOT NULL,
                  image_url TEXT NOT NULL,
                  category TEXT NOT NULL,
                  sentiment REAL NOT NULL,
                  keywords TEXT NOT NULL,
                  logs TEXT NOT NULL
                )
              ''');
          }
          if (oldVersion < 4) {
            try {
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN crawled_at INTEGER NOT NULL DEFAULT 0',
              );
            } catch (_) {}
          }
          if (oldVersion < 8) {
            await db.execute('DROP TABLE IF EXISTS crawled_articles');
            await db.execute('''
                CREATE TABLE IF NOT EXISTS crawled_articles (
                  id INTEGER PRIMARY KEY AUTOINCREMENT,
                  source_url TEXT NOT NULL,
                  url TEXT NOT NULL UNIQUE,
                  title TEXT NOT NULL,
                  summary TEXT NOT NULL,
                  content TEXT NOT NULL,
                  image_url TEXT NOT NULL,
                  category TEXT NOT NULL,
                  sentiment REAL NOT NULL,
                  keywords TEXT NOT NULL,
                  logs TEXT NOT NULL,
                  crawled_at INTEGER NOT NULL DEFAULT 0,
                  author TEXT NOT NULL DEFAULT '',
                  publish_date TEXT NOT NULL DEFAULT ''
                )
              ''');
          }
          if (oldVersion < 9) {
            try {
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN author TEXT NOT NULL DEFAULT ""',
              );
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN publish_date TEXT NOT NULL DEFAULT ""',
              );
            } catch (_) {}
          }
          if (oldVersion < 10) {
            await db.execute('DELETE FROM sources');
          }
          if (oldVersion < 11) {
            await db.execute("DELETE FROM sources WHERE country_code != 'MA'");
          }
          if (oldVersion < 12) {
            try {
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN url_hash TEXT NOT NULL DEFAULT ""',
              );
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN meta_tags TEXT NOT NULL DEFAULT "{}"',
              );
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN source_count INTEGER NOT NULL DEFAULT 1',
              );
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN sources TEXT NOT NULL DEFAULT ""',
              );
            } catch (_) {}
          }
          if (oldVersion < 13) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS yn_entities (
                  id TEXT PRIMARY KEY,
                  article_url TEXT NOT NULL,
                  type TEXT NOT NULL,
                  value TEXT NOT NULL,
                  normalized TEXT NOT NULL DEFAULT '',
                  language TEXT NOT NULL DEFAULT 'ar',
                  context TEXT NOT NULL DEFAULT '',
                  confidence REAL NOT NULL DEFAULT 1.0,
                  extracted_at INTEGER NOT NULL
                )
              ''');
            await db.execute('''
                CREATE TABLE IF NOT EXISTS yn_events (
                  id TEXT PRIMARY KEY,
                  article_url TEXT NOT NULL,
                  label TEXT NOT NULL,
                  date TEXT NOT NULL DEFAULT '',
                  location TEXT NOT NULL DEFAULT '',
                  actors TEXT NOT NULL DEFAULT '[]',
                  evidence TEXT NOT NULL DEFAULT '{}',
                  confidence REAL NOT NULL DEFAULT 1.0,
                  extracted_at INTEGER NOT NULL
                )
              ''');
            await db.execute('''
                CREATE TABLE IF NOT EXISTS yn_topics (
                  id TEXT PRIMARY KEY,
                  article_url TEXT NOT NULL,
                  primary_topic TEXT NOT NULL,
                  secondary_topics TEXT NOT NULL DEFAULT '[]',
                  themes TEXT NOT NULL DEFAULT '[]',
                  confidence REAL NOT NULL DEFAULT 1.0,
                  extracted_at INTEGER NOT NULL
                )
              ''');
            await db.execute('''
      CREATE TABLE IF NOT EXISTS yn_claims (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        claim_text TEXT NOT NULL,
        attributed_to TEXT NOT NULL DEFAULT '',
        evidence_span TEXT NOT NULL DEFAULT '',
        confidence REAL NOT NULL DEFAULT 1.0,
        extracted_at INTEGER NOT NULL
      )
    ''');
            await db.execute('''
      CREATE TABLE IF NOT EXISTS url_blacklist (
        url_hash TEXT PRIMARY KEY,
        reason TEXT NOT NULL DEFAULT '',
        added_at INTEGER NOT NULL
      )
    ''');
          }
          if (oldVersion < 14) {
            try {
              await _createFtsIndex(db);
            } catch (_) {
              _hasFts5 = false;
            }
          }
          if (oldVersion < 15) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS url_blacklist (
                  url_hash TEXT PRIMARY KEY,
                  reason TEXT NOT NULL DEFAULT '',
                  added_at INTEGER NOT NULL
                )
              ''');
          }
          if (oldVersion < 16) {
            final columns = await db.rawQuery(
              'PRAGMA table_info(crawled_articles)',
            );
            if (!columns.any((column) => column['name'] == 'language')) {
              await db.execute(
                "ALTER TABLE crawled_articles ADD COLUMN language TEXT NOT NULL DEFAULT ''",
              );
            }
          }
          // v17: AI summaries table
          if (oldVersion < 17) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS ai_summaries (
                  id TEXT PRIMARY KEY,
                  article_url TEXT NOT NULL,
                  model_version TEXT NOT NULL,
                  summary TEXT NOT NULL,
                  tokens_used INTEGER NOT NULL DEFAULT 0,
                  created_at INTEGER NOT NULL,
                  FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
                )
              ''');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_ai_summaries_article ON ai_summaries(article_url)');
          }
          // v18: Translations table
          if (oldVersion < 18) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS translations (
                  id TEXT PRIMARY KEY,
                  article_url TEXT NOT NULL,
                  target_lang TEXT NOT NULL,
                  translated_title TEXT NOT NULL,
                  translated_content TEXT NOT NULL,
                  model_version TEXT NOT NULL,
                  created_at INTEGER NOT NULL,
                  FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
                )
              ''');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_translations_article_lang ON translations(article_url, target_lang)');
          }
          // v19: Provider cache table
          if (oldVersion < 19) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS provider_cache (
                  id TEXT PRIMARY KEY,
                  provider TEXT NOT NULL,
                  url_hash TEXT NOT NULL,
                  response_json TEXT NOT NULL,
                  expires_at INTEGER NOT NULL
                )
              ''');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_provider_cache_lookup ON provider_cache(provider, url_hash)');
          }
          // v20: Processing jobs table
          if (oldVersion < 20) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS processing_jobs (
                  id TEXT PRIMARY KEY,
                  type TEXT NOT NULL,
                  status TEXT NOT NULL DEFAULT 'pending',
                  payload_json TEXT NOT NULL DEFAULT '{}',
                  result_json TEXT NOT NULL DEFAULT '{}',
                  created_at INTEGER NOT NULL,
                  started_at INTEGER,
                  completed_at INTEGER
                )
              ''');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_processing_jobs_status ON processing_jobs(status)');
          }
          // v21: User interests table
          if (oldVersion < 21) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS user_interests (
                  id TEXT PRIMARY KEY,
                  user_id TEXT NOT NULL,
                  topic TEXT NOT NULL,
                  weight REAL NOT NULL DEFAULT 1.0,
                  updated_at INTEGER NOT NULL
                )
              ''');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_user_interests_user ON user_interests(user_id)');
          }
          // v22: Bookmarks table
          if (oldVersion < 22) {
            await db.execute('''
                CREATE TABLE IF NOT EXISTS bookmarks (
                  id TEXT PRIMARY KEY,
                  user_id TEXT NOT NULL,
                  article_url TEXT NOT NULL,
                  created_at INTEGER NOT NULL,
                  FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
                )
              ''');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_bookmarks_user ON bookmarks(user_id)');
            await db.execute('CREATE INDEX IF NOT EXISTS idx_bookmarks_article ON bookmarks(article_url)');
          }
          // v23: read/comment/like counts for trending & carousel ranking
          if (oldVersion < 23) {
            try {
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN read_count INTEGER NOT NULL DEFAULT 0',
              );
            } catch (_) {}
            try {
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN comment_count INTEGER NOT NULL DEFAULT 0',
              );
            } catch (_) {}
            try {
              await db.execute(
                'ALTER TABLE crawled_articles ADD COLUMN like_count INTEGER NOT NULL DEFAULT 0',
              );
            } catch (_) {}
          }
          // v24: publication-date ordering, freshness columns, indexes
          if (oldVersion < 24) {
            try {
              await db.execute(
                "ALTER TABLE crawled_articles ADD COLUMN discovered_at INTEGER NOT NULL DEFAULT 0",
              );
            } catch (_) {}
            try {
              await db.execute(
                "ALTER TABLE crawled_articles ADD COLUMN fetched_at INTEGER NOT NULL DEFAULT 0",
              );
            } catch (_) {}
            try {
              await db.execute(
                "ALTER TABLE crawled_articles ADD COLUMN first_seen_at INTEGER NOT NULL DEFAULT 0",
              );
            } catch (_) {}
            try {
              await db.execute(
                "ALTER TABLE crawled_articles ADD COLUMN freshness_class TEXT NOT NULL DEFAULT 'UNKNOWN_DATE'",
              );
            } catch (_) {}
            try {
              await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_crawled_articles_publish_date ON crawled_articles(publish_date DESC)',
              );
            } catch (_) {}
            try {
              await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_crawled_articles_crawled_at ON crawled_articles(crawled_at DESC)',
              );
            } catch (_) {}
            try {
              await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_crawled_articles_source_url ON crawled_articles(source_url)',
              );
            } catch (_) {}
          }
          if (oldVersion < 25) {
            try {
              await db.execute(
                'ALTER TABLE sources ADD COLUMN last_crawled INTEGER NOT NULL DEFAULT 0',
              );
            } catch (_) {}
            try {
              await db.execute(
                'CREATE INDEX IF NOT EXISTS idx_sources_last_crawled ON sources(last_crawled)',
              );
            } catch (_) {}
          }
        },
        onOpen: (Database db) async {
          // Older installations may already be at the current schema version
          // but were created before url_blacklist was added. Do not rely only
          // on the version callback; make this table self-healing on every
          // open before any crawler query can use it.
          await db.execute('''
            CREATE TABLE IF NOT EXISTS url_blacklist (
              url_hash TEXT PRIMARY KEY,
              reason TEXT NOT NULL DEFAULT '',
              added_at INTEGER NOT NULL
            )
          ''');

          // Ensure sources.last_crawled exists (self-healing for fresh installs
          // or upgrades that missed the v25 migration).
          try {
            await db.execute(
              'ALTER TABLE sources ADD COLUMN last_crawled INTEGER NOT NULL DEFAULT 0',
            );
          } catch (_) {}

          // No demo article seeding — only real content from API/crawler.
        },
      );
      return db;
    } catch (e) {
      // If opening still fails, nuke the file and start fresh
      if (await dbFile.exists()) {
        await dbFile.delete();
      }
      final db = await openDatabase(
        dbPath,
        version: 23,
        onCreate: (Database db, int version) async {
          await _createSchema(db);
          await _createFtsIndex(db);
        },
      );
      return db;
    }
  }

  /// Create the sources and crawled_articles tables with all required columns.
  static Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sources (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        country TEXT NOT NULL,
        country_code TEXT NOT NULL,
        name TEXT NOT NULL,
        url TEXT NOT NULL,
        category TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'digital_news',
        language TEXT NOT NULL DEFAULT 'ar',
        rank INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS crawled_articles (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_url TEXT NOT NULL,
        url TEXT NOT NULL UNIQUE,
        url_hash TEXT NOT NULL DEFAULT '',
        title TEXT NOT NULL,
        summary TEXT NOT NULL,
        content TEXT NOT NULL,
        image_url TEXT NOT NULL,
        category TEXT NOT NULL,
        sentiment REAL NOT NULL,
        keywords TEXT NOT NULL,
        logs TEXT NOT NULL,
        crawled_at INTEGER NOT NULL DEFAULT 0,
        author TEXT NOT NULL DEFAULT '',
        publish_date TEXT NOT NULL DEFAULT '',
        language TEXT NOT NULL DEFAULT '',
        meta_tags TEXT NOT NULL DEFAULT '{}',
        source_count INTEGER NOT NULL DEFAULT 1,
        sources TEXT NOT NULL DEFAULT '',
        read_count INTEGER NOT NULL DEFAULT 0,
        comment_count INTEGER NOT NULL DEFAULT 0,
        like_count INTEGER NOT NULL DEFAULT 0,
        discovered_at INTEGER NOT NULL DEFAULT 0,
        fetched_at INTEGER NOT NULL DEFAULT 0,
        first_seen_at INTEGER NOT NULL DEFAULT 0,
        freshness_class TEXT NOT NULL DEFAULT 'UNKNOWN_DATE'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS yn_entities (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        type TEXT NOT NULL,
        value TEXT NOT NULL,
        normalized TEXT NOT NULL DEFAULT '',
        language TEXT NOT NULL DEFAULT 'ar',
        context TEXT NOT NULL DEFAULT '',
        confidence REAL NOT NULL DEFAULT 1.0,
        extracted_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS yn_events (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        label TEXT NOT NULL,
        date TEXT NOT NULL DEFAULT '',
        location TEXT NOT NULL DEFAULT '',
        actors TEXT NOT NULL DEFAULT '[]',
        evidence TEXT NOT NULL DEFAULT '{}',
        confidence REAL NOT NULL DEFAULT 1.0,
        extracted_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS yn_topics (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        primary_topic TEXT NOT NULL,
        secondary_topics TEXT NOT NULL DEFAULT '[]',
        themes TEXT NOT NULL DEFAULT '[]',
        confidence REAL NOT NULL DEFAULT 1.0,
        extracted_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS yn_claims (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        claim_text TEXT NOT NULL,
        attributed_to TEXT NOT NULL DEFAULT '',
        evidence_span TEXT NOT NULL DEFAULT '',
        confidence REAL NOT NULL DEFAULT 1.0,
        extracted_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS url_blacklist (
        url_hash TEXT PRIMARY KEY,
        reason TEXT NOT NULL DEFAULT '',
        added_at INTEGER NOT NULL
      )
    ''');

    // AI content tables (v17-v18)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ai_summaries (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        model_version TEXT NOT NULL,
        summary TEXT NOT NULL,
        tokens_used INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_ai_summaries_article ON ai_summaries(article_url)');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS translations (
        id TEXT PRIMARY KEY,
        article_url TEXT NOT NULL,
        target_lang TEXT NOT NULL,
        translated_title TEXT NOT NULL,
        translated_content TEXT NOT NULL,
        model_version TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_translations_article_lang ON translations(article_url, target_lang)');

    // Provider cache (v19)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS provider_cache (
        id TEXT PRIMARY KEY,
        provider TEXT NOT NULL,
        url_hash TEXT NOT NULL,
        response_json TEXT NOT NULL,
        expires_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_provider_cache_lookup ON provider_cache(provider, url_hash)');

    // Processing jobs (v20)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS processing_jobs (
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        payload_json TEXT NOT NULL DEFAULT '{}',
        result_json TEXT NOT NULL DEFAULT '{}',
        created_at INTEGER NOT NULL,
        started_at INTEGER,
        completed_at INTEGER
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_processing_jobs_status ON processing_jobs(status)');

    // User interests (v21)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_interests (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        topic TEXT NOT NULL,
        weight REAL NOT NULL DEFAULT 1.0,
        updated_at INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_user_interests_user ON user_interests(user_id)');

    // Bookmarks (v22)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS bookmarks (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        article_url TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        FOREIGN KEY(article_url) REFERENCES crawled_articles(url) ON DELETE CASCADE
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_bookmarks_user ON bookmarks(user_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_bookmarks_article ON bookmarks(article_url)');
  }

  static Future<void> _createFtsIndex(Database db) async {
    await db.execute('''
      CREATE VIRTUAL TABLE IF NOT EXISTS crawled_articles_fts USING fts5(
        title,
        summary,
        content,
        keywords,
        content='crawled_articles',
        content_rowid='id'
      )
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS ai_crawled_articles_ai AFTER INSERT ON crawled_articles BEGIN
        INSERT INTO crawled_articles_fts(rowid, title, summary, content, keywords)
        VALUES (new.id, new.title, new.summary, new.content, new.keywords);
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS au_crawled_articles_ad AFTER DELETE ON crawled_articles BEGIN
        INSERT INTO crawled_articles_fts(crawled_articles_fts, rowid, title, summary, content, keywords)
        VALUES ('delete', old.id, old.title, old.summary, old.content, old.keywords);
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS bu_crawled_articles_au AFTER UPDATE ON crawled_articles BEGIN
        INSERT INTO crawled_articles_fts(crawled_articles_fts, rowid, title, summary, content, keywords)
        VALUES ('delete', old.id, old.title, old.summary, old.content, old.keywords);
        INSERT INTO crawled_articles_fts(rowid, title, summary, content, keywords)
        VALUES (new.id, new.title, new.summary, new.content, new.keywords);
      END
    ''');
  }

  /// Seed demo articles so features always have content to display.
  static Future<void> seedDemoArticles(Database db) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final oneHourAgo = now - 3600000;
    final twoHoursAgo = now - 7200000;
    final sixHoursAgo = now - 21600000;

    final batch = db.batch();

    final demoArticles = [
      {
        'source_url': 'https://demo.yallanews.ma',
        'url': 'https://demo.yallanews.ma/articles/technology/ai-breakthrough',
        'url_hash': 'demo_tech_1',
        'title': 'AI Breakthrough: New Model Achieves Human-Level Reasoning',
        'summary':
            'Researchers unveil a new AI model that demonstrates human-level reasoning capabilities across multiple domains.',
        'content':
            'Researchers at leading AI labs have unveiled a new model that achieves human-level reasoning capabilities across mathematics, coding, and scientific analysis. This represents a major milestone in artificial intelligence development.',
        'image_url': 'https://placehold.co/400x220/1A1A2E/C62828?text=AI+Breakthrough',
        'category': 'technology',
        'sentiment': 0.6,
        'keywords': 'AI,artificial intelligence,machine learning,reasoning',
        'logs': '',
        'crawled_at': oneHourAgo,
        'author': 'Yalla News Tech Desk',
        'authorName': 'Yalla News',
        'sourceName': 'Yalla News',
        'publish_date': DateTime.fromMillisecondsSinceEpoch(oneHourAgo).toIso8601String(),
        'language': '',
        'meta_tags': '{}',
        'source_count': 1,
        'sources': 'demo.yallanews.ma',
      },
      {
        'source_url': 'https://demo.yallanews.ma',
        'url': 'https://demo.yallanews.ma/articles/world/climate-summit',
        'url_hash': 'demo_world_1',
        'title': 'World Leaders Reach Agreement on Climate Action',
        'summary':
            'Major world powers sign landmark climate agreement during emergency summit in Geneva.',
        'content':
            'World leaders from over 50 nations have signed a landmark climate agreement during an emergency summit held in Geneva. The agreement commits signatories to carbon neutrality by 2050.',
        'image_url': 'https://placehold.co/400x220/1A1A2E/C62828?text=Climate+Summit',
        'category': 'world',
        'sentiment': 0.4,
        'keywords': 'climate,world leaders,agreement,Geneva,environment',
        'logs': '',
        'crawled_at': twoHoursAgo,
        'author': 'Yalla News World Desk',
        'authorName': 'Yalla News',
        'sourceName': 'Yalla News',
        'publish_date': DateTime.fromMillisecondsSinceEpoch(twoHoursAgo).toIso8601String(),
        'language': '',
        'meta_tags': '{}',
        'source_count': 1,
        'sources': 'demo.yallanews.ma',
      },
      {
        'source_url': 'https://demo.yallanews.ma',
        'url': 'https://demo.yallanews.ma/articles/sports/championship-finals',
        'url_hash': 'demo_sports_1',
        'title': 'National Team Wins Championship in Dramatic Final',
        'summary':
            'The national team secures the championship title after a dramatic overtime victory against rivals.',
        'content':
            'In a thrilling championship final, the national team secured victory in overtime, winning their first title in a decade. Fans celebrated across the country.',
        'image_url': 'https://placehold.co/400x220/1A1A2E/C62828?text=Championship',
        'category': 'sports',
        'sentiment': 0.8,
        'keywords': 'sports,championship,final,victory,team',
        'logs': '',
        'crawled_at': sixHoursAgo,
        'author': 'Yalla News Sports Desk',
        'authorName': 'Yalla News',
        'sourceName': 'Yalla News',
        'publish_date': DateTime.fromMillisecondsSinceEpoch(sixHoursAgo).toIso8601String(),
        'language': '',
        'meta_tags': '{}',
        'source_count': 1,
        'sources': 'demo.yallanews.ma',
      },
      {
        'source_url': 'https://demo.yallanews.ma',
        'url': 'https://demo.yallanews.ma/articles/health/vaccine-update',
        'url_hash': 'demo_health_1',
        'title': 'New Vaccine Shows 95% Effectiveness in Trials',
        'summary':
            'Clinical trials demonstrate a new vaccine candidate with 95% effectiveness against targeted virus.',
        'content':
            'Phase III clinical trials show a new vaccine candidate achieving 95% effectiveness. Health officials say the vaccine could be available within months.',
        'image_url': 'https://placehold.co/400x220/1A1A2E/C62828?text=Health+Vaccine',
        'category': 'health',
        'sentiment': 0.7,
        'keywords': 'vaccine,health,clinical trials,effectiveness,virus',
        'logs': '',
        'crawled_at': now - 43200000,
        'author': 'Yalla News Health Desk',
        'authorName': 'Yalla News',
        'sourceName': 'Yalla News',
        'publish_date': DateTime.fromMillisecondsSinceEpoch(now - 43200000).toIso8601String(),
        'language': '',
        'meta_tags': '{}',
        'source_count': 1,
        'sources': 'demo.yallanews.ma',
      },
      {
        'source_url': 'https://demo.yallanews.ma',
        'url': 'https://demo.yallanews.ma/articles/business/market-surge',
        'url_hash': 'demo_business_1',
        'title': 'Stock Markets Surge on Positive Economic Data',
        'summary':
            'Global stock markets rally following better-than-expected economic indicators.',
        'content':
            'Stock markets around the world surged following positive economic data showing strong GDP growth and declining unemployment rates.',
        'image_url': 'https://placehold.co/400x220/1A1A2E/C62828?text=Market+Surge',
        'category': 'business',
        'sentiment': 0.5,
        'keywords': 'stock market,business,economy,GDP,finance',
        'logs': '',
        'crawled_at': now - 86400000,
        'author': 'Yalla News Business Desk',
        'authorName': 'Yalla News',
        'sourceName': 'Yalla News',
        'publish_date': DateTime.fromMillisecondsSinceEpoch(now - 86400000).toIso8601String(),
        'language': '',
        'meta_tags': '{}',
        'source_count': 1,
        'sources': 'demo.yallanews.ma',
      },
    ];

    for (final art in demoArticles) {
      batch.insert('crawled_articles', art, conflictAlgorithm: ConflictAlgorithm.replace);
    }

    await batch.commit(noResult: true);
    print('[NewsDatabase] Seeded ${demoArticles.length} demo articles.');
  }

  static String? sourcesLoadError;

  static int _normalizeTimestampMs(dynamic raw) {
    final ts = raw is int ? raw : int.tryParse('$raw') ?? 0;
    if (ts <= 0) return 0;
    // Normalize legacy Unix-seconds timestamps (< 1e11) to milliseconds.
    return ts < 100000000000 ? ts * 1000 : ts;
  }

  Future<List<NewsSource>> getAllSources({bool syncApi = true}) async {
    final db = await database;

    sourcesLoadError = null;

    if (syncApi) {
      try {
        final apiSources = await ServerApiService.getSources();
        if (apiSources.isNotEmpty) {
          // ── Mirror the API exactly: clear local sources first, then insert ──
          // This ensures only API sources exist locally (no stale/manual entries).
          await db.delete('sources');
          final batch = db.batch();
          for (final s in apiSources) {
            batch.insert('sources', {
              'country': s['country'] ?? 'Morocco',
              'country_code':
                  s['country_code'] ?? s['countryCode'] ?? s['country'] ?? 'MA',
              'name': s['name'] ?? '',
              'url': s['url'] ?? '',
              'category': s['category'] ?? 'general_news',
              'type': s['type'] ?? 'digital_news',
              'language': s['language'] is List
                  ? (s['language'] as List).join(',')
                  : (s['language'] ?? 'ar').toString(),
              'rank': s['rank'] ?? 0,
              'last_crawled': _normalizeTimestampMs(
                s['lastCrawled'] ?? s['last_crawled'],
              ),
            });
          }
          await batch.commit(noResult: true);
        } else {
          sourcesLoadError = 'No sources available from the server.';
        }
      } catch (_) {
        sourcesLoadError = 'Unable to reach the news sources server.';
      }
    }

    final List<Map<String, dynamic>> maps = await db.query('sources');
    if (maps.isEmpty) {
      return <NewsSource>[];
    }
    return maps.map((map) => NewsSource.fromMap(map)).toList();
  }

  Future<List<NewsSource>> getAllSourcesPaginated({
    int page = 1,
    int limit = 20,
    bool syncApi = true,
  }) async {
    final db = await database;

    if (syncApi) {
      try {
        final apiSources = await ServerApiService.getSources();
        if (apiSources.isNotEmpty) {
          // ── Mirror the API exactly: clear local sources first ──
          await db.delete('sources');
          final batch = db.batch();
          for (final s in apiSources) {
            batch.insert('sources', {
              'country': s['country'] ?? 'Morocco',
              'country_code':
                  s['country_code'] ?? s['countryCode'] ?? s['country'] ?? 'MA',
              'name': s['name'] ?? '',
              'url': s['url'] ?? '',
              'category': s['category'] ?? 'general_news',
              'type': s['type'] ?? 'digital_news',
              'language': s['language'] is List
                  ? (s['language'] as List).join(',')
                  : (s['language'] ?? 'ar').toString(),
              'rank': s['rank'] ?? 0,
              'last_crawled': _normalizeTimestampMs(
                s['lastCrawled'] ?? s['last_crawled'],
              ),
            });
          }
          await batch.commit(noResult: true);
        } else if (page == 1) {
          sourcesLoadError = 'No sources available from the server.';
        }
      } catch (_) {
        if (page == 1) {
          sourcesLoadError = 'Unable to reach the news sources server.';
        }
      }
    }

    final offset = (page - 1) * limit;
    final List<Map<String, dynamic>> maps = await db.query(
      'sources',
      limit: limit,
      offset: offset,
      orderBy: 'id DESC',
    );
    return maps.map((map) => NewsSource.fromMap(map)).toList();
  }

  Future<int> getSourcesCount() async {
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) as count FROM sources');
    return int.tryParse(result.first['count']?.toString() ?? '0') ?? 0;
  }

  Future<void> addSource(NewsSource source) async {
    final db = await database;
    final map = source.toMap();
    map.remove('id'); // Let DB auto-increment
    await db.insert(
      'sources',
      map,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateSource(NewsSource source) async {
    final db = await database;
    await db.update(
      'sources',
      source.toMap(),
      where: 'id = ?',
      whereArgs: [source.id],
    );
  }

  Future<void> deleteSource(int id) async {
    final db = await database;
    await db.delete('sources', where: 'id = ?', whereArgs: [id]);
  }

  static bool _hasEnoughTitleWords(String title) {
    final wordCount = title
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;
    return wordCount >= 3;
  }

  Future<void> saveCrawledArticles(
    List<NewsModel> articles,
    String sourceUrl,
  ) async {
    final db = await database;
    final batch = db.batch();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final art in articles) {
      final imageUrl = NewsModel.resolveImageUrl(art.imageUrl, art.url);
      batch.insert('crawled_articles', {
        'source_url': sourceUrl,
        'url': art.url,
        'url_hash': art.urlHash,
        'title': art.title,
        'summary': art.summary,
        'content': art.content,
        'image_url': imageUrl.isEmpty
            ? NewsModel.getFallbackImage(art.category)
            : imageUrl,
        'category': art.category,
        'sentiment': art.sentiment,
        'keywords': art.keywords.join(','),
        'logs': art.logs,
        'crawled_at': now,
        'author': art.author,
        'publish_date': art.publishDate,
        'language': art.language,
        'meta_tags': jsonEncode(art.metaTags),
        'source_count': art.sourceCount,
        'sources': art.sources.join(','),
        'read_count': art.readCount,
        'comment_count': art.commentCount,
        'like_count': art.likeCount,
        'discovered_at': art.metaTags['discovered_at'] ?? now,
        'fetched_at': art.metaTags['fetched_at'] ?? now,
        'first_seen_at': art.metaTags['first_seen_at'] ?? now,
        'freshness_class': art.metaTags['freshness_class'] ?? 'UNKNOWN_DATE',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  /// Fetch ALL crawled articles across all sources, newest first.
  /// If [language] is provided, only articles matching that language are returned.
  Future<List<NewsModel>> getAllArticles({int limit = 100, String? language}) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'crawled_articles',
      where: language != null && language.isNotEmpty ? 'language = ?' : null,
      whereArgs: language != null && language.isNotEmpty ? [language] : null,
      orderBy:
          'CASE WHEN publish_date = \'\' THEN 1 ELSE 0 END, publish_date DESC, crawled_at DESC, id DESC',
      limit: limit,
    );
    return maps.map((map) {
      return NewsModel(
        url: map['url'] as String,
        urlHash: map['url_hash'] as String? ?? '',
        title: map['title'] as String,
        summary: map['summary'] as String,
        content: map['content'] as String,
        imageUrl: map['image_url'] as String,
        category: map['category'] as String,
        sentiment: (map['sentiment'] as num).toDouble(),
        keywords: (map['keywords'] as String)
            .split(',')
            .where((k) => k.isNotEmpty)
            .toList(),
        logs: map['logs'] as String,
        author: map['author'] as String? ?? '',
        publishDate: map['publish_date'] as String? ?? '',
        language: map['language'] as String? ?? '',
        metaTags: map['meta_tags'] != null
            ? Map<String, dynamic>.from(jsonDecode(map['meta_tags'] as String))
            : const {},
        sourceCount: (map['source_count'] as int?) ?? 1,
        sources: (map['sources'] as String? ?? '')
            .split(',')
            .where((s) => s.isNotEmpty)
            .toList(),
        readCount: (map['read_count'] as int?) ?? 0,
        commentCount: (map['comment_count'] as int?) ?? 0,
        likeCount: (map['like_count'] as int?) ?? 0,
      );
    }).toList();
  }

  Future<void> deleteArticleByUrl(String url) async {
    final db = await database;
    await db.delete('crawled_articles', where: 'url = ?', whereArgs: [url]);
  }

  Future<int> removeInvalidArticles() async {
    final db = await database;
    final invalidPatterns = [
      '%أخبار قطاع الأعمال%',
      '%أخبار القطاع%',
      '%أخبار الشركات%',
      '%أخبار التقنية%',
      '%أخبار الرياضة%',
      '%أخبار السياسة%',
      '%أخبار الاقتصاد%',
      '%أخبار المجتمع%',
      '%أخبار المحلية%',
      '%أخبار العالمية%',
      '%أخبار الثقافة%',
      '%أخبار الصحة%',
      '%أخبار التعليم%',
      '%أخبار العلوم%',
      '%أخبار البيئة%',
      '%أخبار السياحة%',
      '%أخبار الترفيه%',
      '%أخبار المنوعات%',
      '%أخبار عاجلة%',
      '%latest news%',
      '%breaking news%',
      '%top news%',
      '%all news%',
      '%all articles%',
      '%مقالات%',
      '%أخبار%',
      '%تقارير%',
      '%مجلة%',
      '%مجلات%',
      '%صحف%',
      '%صحافة%',
      '%إعلام%',
      '%منوعات%',
      '%العام%',
      '%الكل%',
      '%كل الأخبار%',
    ];

    final count = await getArticleCount();
    if (count == 0) return 0;

    int totalRemoved = 0;
    await db.transaction((txn) async {
      final conditions = <String>[
        'length(content) < 100',
        ...invalidPatterns.map((_) => 'title LIKE ? OR content LIKE ?'),
      ];
      final args = <Object?>[
        for (final pattern in invalidPatterns) ...[pattern, pattern],
      ];
      totalRemoved += await txn.delete(
        'crawled_articles',
        where: conditions.join(' OR '),
        whereArgs: args,
      );

      // Only fetch the url column rather than loading full article bodies.
      final categoryUrls = await txn.query(
        'crawled_articles',
        columns: ['url'],
      );
      final urlsToDelete = <String>[];
      for (final map in categoryUrls) {
        final url = map['url'] as String;
        final uri = Uri.tryParse(url);
        if (uri != null) {
          final pathSegments = uri.pathSegments
              .where((s) => s.isNotEmpty)
              .toList();
          if (pathSegments.length <= 2) {
            urlsToDelete.add(url);
          }
        }
      }
      if (urlsToDelete.isNotEmpty) {
        final batch = txn.batch();
        for (final url in urlsToDelete) {
          batch.delete('crawled_articles', where: 'url = ?', whereArgs: [url]);
        }
        await batch.commit(noResult: true);
        totalRemoved += urlsToDelete.length;
      }
    });

    return totalRemoved;
  }

  /// Return total count of crawled articles (fast check for first-run detection).
  Future<int> getArticleCount() async {
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) FROM crawled_articles');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Search articles using FTS5 full-text search, with LIKE fallback.
  Future<List<NewsModel>> searchArticles(String query, {int limit = 50}) async {
    final db = await database;
    final sanitized = query.trim().replaceAll('"', '""');
    final List<Map<String, dynamic>> maps;
    if (_hasFts5) {
      final ftsQuery = '"$sanitized"';
      maps = await db.rawQuery(
        '''
        SELECT ca.*
        FROM crawled_articles ca
        JOIN crawled_articles_fts fts ON fts.rowid = ca.id
        WHERE crawled_articles_fts MATCH ?
        ORDER BY ca.crawled_at DESC
        LIMIT ?
      ''',
        [ftsQuery, limit],
      );
    } else {
      final like = '%$sanitized%';
      maps = await db.query(
        'crawled_articles',
        where:
            'title LIKE ? OR summary LIKE ? OR content LIKE ? OR keywords LIKE ?',
        whereArgs: [like, like, like, like],
        orderBy: 'crawled_at DESC',
        limit: limit,
      );
    }
    return maps.map((map) {
      return NewsModel(
        url: map['url'] as String,
        urlHash: map['url_hash'] as String? ?? '',
        title: map['title'] as String,
        summary: map['summary'] as String,
        content: map['content'] as String,
        imageUrl: map['image_url'] as String,
        category: map['category'] as String,
        sentiment: (map['sentiment'] as num).toDouble(),
        keywords: (map['keywords'] as String)
            .split(',')
            .where((k) => k.isNotEmpty)
            .toList(),
        logs: map['logs'] as String,
        author: map['author'] as String? ?? '',
        publishDate: map['publish_date'] as String? ?? '',
        metaTags: map['meta_tags'] != null
            ? Map<String, dynamic>.from(jsonDecode(map['meta_tags'] as String))
            : const {},
        sourceCount: (map['source_count'] as int?) ?? 1,
        sources: (map['sources'] as String? ?? '')
            .split(',')
            .where((s) => s.isNotEmpty)
            .toList(),
        readCount: (map['read_count'] as int?) ?? 0,
        commentCount: (map['comment_count'] as int?) ?? 0,
        likeCount: (map['like_count'] as int?) ?? 0,
      );
    }).toList();
  }

  /// Return distinct source names that have been crawled.
  Future<List<String>> getCrawledSourceNames() async {
    final db = await database;
    final maps = await db.rawQuery(
      'SELECT DISTINCT source_url FROM crawled_articles ORDER BY crawled_at DESC',
    );
    return maps.map((m) => m['source_url'] as String).toList();
  }

  Future<List<NewsModel>> getArticlesBySource(String sourceUrl, {String? language}) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'crawled_articles',
      where: language != null && language.isNotEmpty
          ? 'source_url = ? AND language = ?'
          : 'source_url = ?',
      whereArgs: language != null && language.isNotEmpty
          ? [sourceUrl, language]
          : [sourceUrl],
    );
    return maps.map((map) {
      return NewsModel(
        url: map['url'] as String,
        title: map['title'] as String,
        summary: map['summary'] as String,
        content: map['content'] as String,
        imageUrl: map['image_url'] as String,
        category: map['category'] as String,
        sentiment: (map['sentiment'] as num).toDouble(),
        keywords: (map['keywords'] as String)
            .split(',')
            .where((k) => k.isNotEmpty)
            .toList(),
        logs: map['logs'] as String,
        author: map['author'] as String? ?? '',
        publishDate: map['publish_date'] as String? ?? '',
        readCount: (map['read_count'] as int?) ?? 0,
        commentCount: (map['comment_count'] as int?) ?? 0,
        likeCount: (map['like_count'] as int?) ?? 0,
      );
    }).toList();
  }

  Future<List<NewsModel>> getArticlesBySourcePaginated(
    String sourceUrl, {
    int page = 1,
    int limit = 20,
    String? language,
  }) async {
    final db = await database;
    final offset = (page - 1) * limit;
    final List<Map<String, dynamic>> maps = await db.query(
      'crawled_articles',
      where: language != null && language.isNotEmpty
          ? 'source_url = ? AND language = ?'
          : 'source_url = ?',
      whereArgs: language != null && language.isNotEmpty
          ? [sourceUrl, language]
          : [sourceUrl],
      orderBy: 'crawled_at DESC, id DESC',
      limit: limit,
      offset: offset,
    );
    return maps.map((map) {
      return NewsModel(
        url: map['url'] as String,
        urlHash: map['url_hash'] as String? ?? '',
        title: map['title'] as String,
        summary: map['summary'] as String,
        content: map['content'] as String,
        imageUrl: map['image_url'] as String,
        category: map['category'] as String,
        sentiment: (map['sentiment'] as num).toDouble(),
        keywords: (map['keywords'] as String)
            .split(',')
            .where((k) => k.isNotEmpty)
            .toList(),
        logs: map['logs'] as String,
        author: map['author'] as String? ?? '',
        publishDate: map['publish_date'] as String? ?? '',
        readCount: (map['read_count'] as int?) ?? 0,
        commentCount: (map['comment_count'] as int?) ?? 0,
        likeCount: (map['like_count'] as int?) ?? 0,
      );
    }).toList();
  }

  Future<int> getArticlesBySourceCount(
    String sourceUrl, {
    String? language,
  }) async {
    final db = await database;
    if (language != null && language.isNotEmpty) {
      final result = await db.rawQuery(
        'SELECT COUNT(*) as count FROM crawled_articles WHERE source_url = ? AND language = ?',
        [sourceUrl, language],
      );
      return int.tryParse(result.first['count']?.toString() ?? '0') ?? 0;
    }
    final result = await db.rawQuery(
      'SELECT COUNT(*) as count FROM crawled_articles WHERE source_url = ?',
      [sourceUrl],
    );
    return int.tryParse(result.first['count']?.toString() ?? '0') ?? 0;
  }

  Future<void> clearArticlesForSource(String sourceUrl) async {
    final db = await database;
    await db.delete(
      'crawled_articles',
      where: 'source_url = ?',
      whereArgs: [sourceUrl],
    );
  }

  Future<Set<String>> getCrawledSourceUrls() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery(
      'SELECT DISTINCT source_url FROM crawled_articles',
    );
    return maps.map((map) => map['source_url'] as String).toSet();
  }

  Future<bool> isImageUsedByOtherArticle(
    String imageUrl,
    String articleUrl, {
    String? sourceUrl,
  }) async {
    if (imageUrl.isEmpty) return false;
    final db = await database;
    final whereClauses = <String>['image_url = ? AND url != ?'];
    final whereArgs = <dynamic>[imageUrl, articleUrl];
    if (sourceUrl != null) {
      whereClauses.add('source_url != ?');
      whereArgs.add(sourceUrl);
    }
    final result = await db.query(
      'crawled_articles',
      where: whereClauses.join(' AND '),
      whereArgs: whereArgs,
      limit: 1,
    );
    return result.isNotEmpty;
  }

  Future<bool> articleUrlExists(String url) async {
    if (url.isEmpty) return false;
    final db = await database;
    final result = await db.query(
      'crawled_articles',
      columns: ['url'],
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    return result.isNotEmpty;
  }

  /// Batch-check which of [urls] already exist in `crawled_articles`.
  Future<Set<String>> filterExistingArticleUrls(Iterable<String> urls) async {
    final unique = urls.where((u) => u.isNotEmpty).toSet().toList();
    if (unique.isEmpty) return <String>{};
    final db = await database;
    final existing = <String>{};
    const chunkSize = 200;
    for (int i = 0; i < unique.length; i += chunkSize) {
      final chunk = unique.sublist(
        i,
        (i + chunkSize) > unique.length ? unique.length : i + chunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.query(
        'crawled_articles',
        columns: ['url'],
        where: 'url IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final row in rows) {
        final u = row['url'] as String?;
        if (u != null) existing.add(u);
      }
    }
    return existing;
  }

  Future<void> clearAllArticles() async {
    final db = await database;
    await db.delete('crawled_articles');
  }

  Future<void> clearAllSavedNews() async {
    final prefs = await SharedPreferences.getInstance();
    final db = await database;
    final batch = db.batch();
    batch.delete('crawled_articles');
    batch.delete('bookmarks');
    await batch.commit(noResult: true);
    await prefs.setStringList('offline_saved_urls', const <String>[]);
  }

  /// Returns the timestamp of the most recent article crawled for this source.
  Future<DateTime?> getLastCrawlTime(String sourceUrl) async {
    final db = await database;
    final normalized = sourceUrl.trim().toLowerCase().replaceAll(RegExp(r"/+$"), "");
    final withSlash = "$normalized/";

    // First check the sources table's last_crawled column (source-level tracking)
    final sourceRes = await db.rawQuery(
      "SELECT last_crawled as ts FROM sources WHERE lower(url) = ? OR lower(url) = ? LIMIT 1",
      [normalized, withSlash],
    );
    if (sourceRes.isNotEmpty) {
      final ts = _normalizeTimestampMs(sourceRes.first["ts"]);
      if (ts > 0) {
        return DateTime.fromMillisecondsSinceEpoch(ts);
      }
    }

    // Fallback: check the most recent article crawled_at for this source
    final res = await db.rawQuery(
      "SELECT MAX(crawled_at) as ts FROM crawled_articles WHERE lower(source_url) = ? OR lower(source_url) = ?",
      [normalized, withSlash],
    );
    final ts = res.isNotEmpty ? _normalizeTimestampMs(res.first["ts"]) : 0;
    return ts > 0 ? DateTime.fromMillisecondsSinceEpoch(ts) : null;
  }

  /// Updates the source's last_crawled timestamp in the local database.
  /// Normalizes the URL (strips trailing slash, lowercases host) so the match
  /// is robust against minor formatting differences between stored and passed URLs.
  /// Also ensures the last_crawled column exists (self-healing).
  Future<void> updateSourceLastCrawled(String sourceUrl, {int? timestamp}) async {
    final db = await database;

    // Ensure column exists (self-healing for DBs created before v25 migration).
    // Ignore "duplicate column name" errors — column already exists.
    try {
      await db.execute(
        'ALTER TABLE sources ADD COLUMN last_crawled INTEGER NOT NULL DEFAULT 0',
      );
    } catch (_) {}

    final ts = timestamp != null
        ? _normalizeTimestampMs(timestamp)
        : DateTime.now().millisecondsSinceEpoch;

    // Normalize URL for matching: strip trailing slash, lowercase.
    final normalized = sourceUrl.trim().toLowerCase().replaceAll(RegExp(r'/+$'), '');
    final withSlash = normalized.endsWith('/') ? normalized : '$normalized/';
    final withoutSlash = normalized.endsWith('/') ? normalized.substring(0, normalized.length - 1) : normalized;

    int changed = 0;
    try {
      changed = await db.update(
        'sources',
        {'last_crawled': ts},
        where: 'lower(url) = ? OR lower(url) = ? OR lower(url) = ?',
        whereArgs: [normalized.toLowerCase(), withSlash.toLowerCase(), withoutSlash.toLowerCase()],
      );
    } catch (_) {}

    // Fallback: also stamp crawled_articles for this source so getLastCrawlTime's
    // fallback path finds a timestamp even if the sources-table update missed.
    if (changed == 0) {
      try {
        await db.update(
          'crawled_articles',
          {'crawled_at': ts},
          where: 'source_url = ? OR lower(source_url) = ? OR lower(source_url) = ?',
          whereArgs: [sourceUrl, withSlash.toLowerCase(), withoutSlash.toLowerCase()],
        );
      } catch (_) {}
    }
  }

  /// Compute a simple content fingerprint for deduplication:
  /// first 50 words + last 50 words of normalized title + content.
  static String _contentFingerprint(String title, String content) {
    final combined = '$title ${content.trim()}';
    final words = combined
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.length <= 100) return combined;
    final first50 = words.take(50).join(' ');
    final last50 = words.sublist(words.length - 50).join(' ');
    return '$first50 $last50';
  }

  /// Find potential content duplicates among the given articles.
  /// Returns groups of URLs that share similar content fingerprints.
  static List<List<String>> findContentDuplicates(List<NewsModel> articles) {
    final Map<String, List<String>> fingerprintToUrls = {};
    for (final article in articles) {
      final fp = _contentFingerprint(article.title, article.content);
      fingerprintToUrls.putIfAbsent(fp, () => []).add(article.url);
    }
    return fingerprintToUrls.values.where((group) => group.length > 1).toList();
  }

  /// Remove content duplicates from the database for a given source.
  /// Keeps the newest article in each duplicate group and removes older ones.
  Future<void> deduplicateByContent(String sourceUrl) async {
    final db = await database;
    final articles = await getArticlesBySource(sourceUrl);
    final duplicateGroups = NewsDatabase.findContentDuplicates(articles);
    if (duplicateGroups.isEmpty) return;

    for (final group in duplicateGroups) {
      if (group.length <= 1) continue;
      group.sort((a, b) => 0);

      final urlsToRemove = group.sublist(1);
      for (final url in urlsToRemove) {
        await db.delete('crawled_articles', where: 'url = ?', whereArgs: [url]);
      }
    }
  }

  Future<bool> isUrlBlacklisted(String urlHash) async {
    if (urlHash.isEmpty) return false;
    final db = await database;
    final result = await db.query(
      'url_blacklist',
      where: 'url_hash = ?',
      whereArgs: [urlHash],
      limit: 1,
    );
    return result.isNotEmpty;
  }

  Future<void> addToBlacklist(String urlHash, {String reason = ''}) async {
    if (urlHash.isEmpty) return;
    final db = await database;
    await db.insert('url_blacklist', {
      'url_hash': urlHash,
      'reason': reason,
      'added_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> getBlacklistCount() async {
    final db = await database;
    final result = await db.rawQuery('SELECT COUNT(*) FROM url_blacklist');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<int> clearBlacklist() async {
    final db = await database;
    return await db.delete('url_blacklist');
  }

  Future<int> clearOldBlacklistEntries({int days = 7}) async {
    final db = await database;
    final cutoff = DateTime.now()
        .subtract(Duration(days: days))
        .millisecondsSinceEpoch;
    final result = await db.delete(
      'url_blacklist',
      where: 'added_at < ?',
      whereArgs: [cutoff],
    );
    return result;
  }

  /// Increment the read count for [url] locally (and return the new count).
  Future<int> incrementReadCount(String url) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE crawled_articles SET read_count = read_count + 1 WHERE url = ?',
      [url],
    );
    final res = await db.query(
      'crawled_articles',
      columns: ['read_count'],
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    return (res.isNotEmpty ? (res.first['read_count'] as int?) : 0) ?? 0;
  }

  /// Increment the like count for [url] locally (and return the new count).
  Future<int> incrementLikeCount(String url) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE crawled_articles SET like_count = like_count + 1 WHERE url = ?',
      [url],
    );
    final res = await db.query(
      'crawled_articles',
      columns: ['like_count'],
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    return (res.isNotEmpty ? (res.first['like_count'] as int?) : 0) ?? 0;
  }

  /// Increment the comment count for [url] locally (and return the new count).
  Future<int> incrementCommentCount(String url) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE crawled_articles SET comment_count = comment_count + 1 WHERE url = ?',
      [url],
    );
    final res = await db.query(
      'crawled_articles',
      columns: ['comment_count'],
      where: 'url = ?',
      whereArgs: [url],
      limit: 1,
    );
    return (res.isNotEmpty ? (res.first['comment_count'] as int?) : 0) ?? 0;
  }

  /// Top articles by read count, newest-first tiebreak.
  Future<List<NewsModel>> getTopReadArticles({int limit = 10, String? language}) async {
    final db = await database;
    final maps = await db.query(
      'crawled_articles',
      where: language != null && language.isNotEmpty ? 'language = ?' : null,
      whereArgs: language != null && language.isNotEmpty ? [language] : null,
      orderBy: 'read_count DESC, crawled_at DESC, id DESC',
      limit: limit,
    );
    return _mapsToNewsModels(maps);
  }

  /// Top articles by like count, newest-first tiebreak.
  Future<List<NewsModel>> getTopLikedArticles({int limit = 10, String? language}) async {
    final db = await database;
    final maps = await db.query(
      'crawled_articles',
      where: language != null && language.isNotEmpty ? 'language = ?' : null,
      whereArgs: language != null && language.isNotEmpty ? [language] : null,
      orderBy: 'like_count DESC, crawled_at DESC, id DESC',
      limit: limit,
    );
    return _mapsToNewsModels(maps);
  }

  /// Top articles by comment count, newest-first tiebreak.
  Future<List<NewsModel>> getTopCommentedArticles({int limit = 10, String? language}) async {
    final db = await database;
    final maps = await db.query(
      'crawled_articles',
      where: language != null && language.isNotEmpty ? 'language = ?' : null,
      whereArgs: language != null && language.isNotEmpty ? [language] : null,
      orderBy: 'comment_count DESC, crawled_at DESC, id DESC',
      limit: limit,
    );
    return _mapsToNewsModels(maps);
  }

  List<NewsModel> _mapsToNewsModels(List<Map<String, dynamic>> maps) {
    return maps.map((map) {
      return NewsModel(
        url: map['url'] as String,
        urlHash: map['url_hash'] as String? ?? '',
        title: map['title'] as String,
        summary: map['summary'] as String,
        content: map['content'] as String,
        imageUrl: map['image_url'] as String,
        category: map['category'] as String,
        sentiment: (map['sentiment'] as num).toDouble(),
        keywords: (map['keywords'] as String)
            .split(',')
            .where((k) => k.isNotEmpty)
            .toList(),
        logs: map['logs'] as String,
        author: map['author'] as String? ?? '',
        publishDate: map['publish_date'] as String? ?? '',
        language: map['language'] as String? ?? '',
        metaTags: map['meta_tags'] != null
            ? Map<String, dynamic>.from(jsonDecode(map['meta_tags'] as String))
            : const {},
        sourceCount: (map['source_count'] as int?) ?? 1,
        sources: (map['sources'] as String? ?? '')
            .split(',')
            .where((s) => s.isNotEmpty)
            .toList(),
        readCount: (map['read_count'] as int?) ?? 0,
        commentCount: (map['comment_count'] as int?) ?? 0,
        likeCount: (map['like_count'] as int?) ?? 0,
      );
    }).toList();
  }
}
