<?php
declare(strict_types=1);

require_once __DIR__ . '/../helpers.php';
require_once __DIR__ . '/../db.php';

require_get();
no_cache_headers();

try {
    $db = Database::getInstance();

    $languages = [];
    $seen = [];

    // Collect distinct languages from sources
    try {
        $stmt = $db->query("SELECT DISTINCT language FROM yn_sources WHERE language IS NOT NULL AND language != ''");
        foreach ($stmt->fetchAll() as $row) {
            $lang = trim((string)($row['language'] ?? ''));
            if ($lang !== '' && !isset($seen[$lang])) {
                $seen[$lang] = true;
                $languages[] = ['code' => $lang];
            }
        }
    } catch (Exception $e) {
        error_log('Languages sources failed: ' . $e->getMessage());
    }

    // Collect distinct languages from news
    try {
        $cols = $db->query('SHOW COLUMNS FROM yn_news')->fetchAll(PDO::FETCH_COLUMN, 0);
        if (in_array('language', $cols, true)) {
            $stmt = $db->query("SELECT DISTINCT language FROM yn_news WHERE language IS NOT NULL AND language != ''");
            foreach ($stmt->fetchAll() as $row) {
                $lang = trim((string)($row['language'] ?? ''));
                if ($lang !== '' && !isset($seen[$lang])) {
                    $seen[$lang] = true;
                    $languages[] = ['code' => $lang];
                }
            }
        }
    } catch (Exception $e) {
        error_log('Languages news failed: ' . $e->getMessage());
    }

    // Fallback defaults if the tables are empty
    if (empty($languages)) {
        $languages = [
            ['code' => 'ar'], ['code' => 'en'], ['code' => 'fr'], ['code' => 'tr'],
        ];
    }

    usort($languages, fn($a, $b) => strcmp($a['code'], $b['code']));

    json_response([
        'success' => true,
        'languages' => $languages,
        'count' => count($languages),
    ]);
} catch (Exception $e) {
    error_log('List languages error: ' . $e->getMessage());
    json_response(['error' => 'Failed to fetch languages', 'details' => $e->getMessage()], 500);
}
