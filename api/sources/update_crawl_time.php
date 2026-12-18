<?php
declare(strict_types=1);

require_once __DIR__ . '/../helpers.php';
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/source_crawl_helpers.php';

require_post();
no_cache_headers();

$input = get_json_input();
$url = sanitize_string($input['url'] ?? '', 512);
$id = sanitize_string($input['id'] ?? '', 64);
$deviceId = sanitize_string($input['device_id'] ?? '', 128);
$releaseOnly = !empty($input['release_only']);
$lastCrawled = isset($input['last_crawled'])
    ? normalize_crawl_timestamp_ms(intval($input['last_crawled']))
    : source_now_ms();

if (empty($url) && empty($id)) {
    json_response(['error' => 'Missing source url or id'], 400);
}

$normalizedUrl = !empty($url) ? normalize_source_url($url) : '';

try {
    $db = Database::getInstance();
    ensure_source_crawl_columns($db);

    $nowMs = source_now_ms();
    [$whereSql, $matchParams] = build_source_match_where($id, $normalizedUrl);

    if ($releaseOnly) {
        if (!empty($deviceId)) {
            $stmt = $db->query(
                "UPDATE yn_sources
                 SET crawl_locked_by = NULL, crawl_locked_until = NULL
                 WHERE {$whereSql} AND crawl_locked_by = :device_id",
                array_merge($matchParams, [':device_id' => $deviceId])
            );
        } else {
            $stmt = $db->query(
                "UPDATE yn_sources
                 SET crawl_locked_by = NULL, crawl_locked_until = NULL
                 WHERE {$whereSql}",
                $matchParams
            );
        }
        $affected = intval($stmt->rowCount());

        json_response([
            'success' => true,
            'released' => true,
            'affected' => $affected,
            'server_time_ms' => $nowMs,
        ]);
    }

    // Update last_crawled and release any lock held by this device (or expired/unowned).
    if (!empty($deviceId)) {
        $stmt = $db->query(
            "UPDATE yn_sources
             SET last_crawled = :last,
                 crawl_locked_by = CASE
                     WHEN crawl_locked_by = :device_id OR crawl_locked_until IS NULL OR crawl_locked_until < :now_ms THEN NULL
                     ELSE crawl_locked_by
                 END,
                 crawl_locked_until = CASE
                     WHEN crawl_locked_by = :device_id_2 OR crawl_locked_until IS NULL OR crawl_locked_until < :now_ms_2 THEN NULL
                     ELSE crawl_locked_until
                 END
             WHERE {$whereSql}",
            array_merge($matchParams, [
                ':last' => $lastCrawled,
                ':device_id' => $deviceId,
                ':device_id_2' => $deviceId,
                ':now_ms' => $nowMs,
                ':now_ms_2' => $nowMs,
            ])
        );
    } else {
        $stmt = $db->query(
            "UPDATE yn_sources
             SET last_crawled = :last,
                 crawl_locked_by = NULL,
                 crawl_locked_until = NULL
             WHERE {$whereSql}",
            array_merge($matchParams, [':last' => $lastCrawled])
        );
    }

    $affected = intval($stmt->rowCount());
    error_log('update_crawl_time: url=' . $url . ' normalized=' . $normalizedUrl . ' id=' . $id . ' last_crawled=' . $lastCrawled . ' affected=' . $affected);

    json_response([
        'success' => true,
        'affected' => $affected,
        'last_crawled' => $lastCrawled,
        'input_url' => $url,
        'input_id' => $id,
    ]);
} catch (Exception $e) {
    error_log('Update crawl time error: ' . $e->getMessage());
    json_response(['error' => 'Failed to update crawl time', 'details' => $e->getMessage()], 500);
}
