<?php
declare(strict_types=1);

/**
 * Shared helpers for yn_sources crawl locking and last_crawled updates.
 */

function source_now_ms(): int {
    return (int) round(microtime(true) * 1000);
}

function normalize_crawl_timestamp_ms(int $ts): int {
    if ($ts <= 0) {
        return source_now_ms();
    }
    // Convert legacy Unix-seconds timestamps (< 1e11) to milliseconds.
    return $ts < 100000000000 ? ($ts * 1000) : $ts;
}

function normalize_source_url(string $u): string {
    $u = trim($u);
    $u = rtrim($u, '/');
    $parsed = parse_url($u);
    if ($parsed === false) {
        return strtolower($u);
    }
    $scheme = isset($parsed['scheme']) ? strtolower($parsed['scheme']) : 'https';
    $host = isset($parsed['host']) ? strtolower($parsed['host']) : '';
    $port = isset($parsed['port']) ? ':' . $parsed['port'] : '';
    $path = isset($parsed['path']) ? $parsed['path'] : '/';
    $query = isset($parsed['query']) ? '?' . $parsed['query'] : '';
    $fragment = isset($parsed['fragment']) ? '#' . $parsed['fragment'] : '';
    return $scheme . '://' . $host . $port . $path . $query . $fragment;
}

function ensure_source_crawl_columns(Database $db): void {
    $columns = [
        'last_crawled' => 'BIGINT DEFAULT NULL',
        'crawl_locked_by' => 'VARCHAR(128) DEFAULT NULL',
        'crawl_locked_until' => 'BIGINT DEFAULT NULL',
    ];
    foreach ($columns as $col => $def) {
        try {
            $db->query("ALTER TABLE yn_sources ADD COLUMN {$col} {$def}");
        } catch (Exception $e) {
            $msg = $e->getMessage();
            if (strpos($msg, 'Duplicate column name') === false &&
                strpos($msg, 'already exists') === false) {
                error_log("source_crawl_helpers: column {$col} check warning: " . $msg);
            }
        }
    }
}

/**
 * Builds SQL WHERE clause and bound params for matching a source by id or URL variants.
 * Returns [whereSql, params, hasId].
 */
function build_source_match_where(string $id, string $normalizedUrl): array {
    $hasValidId = !empty($id) && $id !== '0';
    $conditions = [];
    $params = [];

    if ($hasValidId) {
        $conditions[] = 'id = :match_id';
        $params[':match_id'] = $id;
    }
    if (!empty($normalizedUrl)) {
        $urlNoSlash = rtrim($normalizedUrl, '/');
        $urlWithSlash = $urlNoSlash . '/';
        $conditions[] = 'url = :match_url_exact';
        $conditions[] = 'url = :match_url_noslash';
        $conditions[] = 'url = :match_url_slash';
        $params[':match_url_exact'] = $normalizedUrl;
        $params[':match_url_noslash'] = $urlNoSlash;
        $params[':match_url_slash'] = $urlWithSlash;
    }

    if (empty($conditions)) {
        return ['1 = 0', [], false];
    }

    return ['(' . implode(' OR ', $conditions) . ')', $params, $hasValidId];
}
