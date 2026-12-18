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
$leaseMs = isset($input['lease_ms']) ? intval($input['lease_ms']) : 120000;
$leaseMs = max(15000, min(300000, $leaseMs));
$cooldownMs = isset($input['cooldown_ms']) ? max(0, intval($input['cooldown_ms'])) : 0;

if (empty($url) && empty($id)) {
    json_response(['success' => false, 'error' => 'Missing source url or id'], 400);
}
if (empty($deviceId)) {
    json_response(['success' => false, 'error' => 'Missing device_id'], 400);
}

$normalizedUrl = !empty($url) ? normalize_source_url($url) : '';

try {
    $db = Database::getInstance();
    ensure_source_crawl_columns($db);

    $nowMs = source_now_ms();
    $lockedUntil = $nowMs + $leaseMs;
    $cooldownThreshold = $cooldownMs > 0 ? ($nowMs - $cooldownMs) : 0;

    [$whereSql, $matchParams] = build_source_match_where($id, $normalizedUrl);

    $sql = "UPDATE yn_sources
            SET crawl_locked_by = :device_id,
                crawl_locked_until = :locked_until
            WHERE {$whereSql}
              AND (crawl_locked_until IS NULL OR crawl_locked_until < :now_ms OR crawl_locked_by = :device_id_self)";

    $params = array_merge($matchParams, [
        ':device_id' => $deviceId,
        ':device_id_self' => $deviceId,
        ':locked_until' => $lockedUntil,
        ':now_ms' => $nowMs,
    ]);

    if ($cooldownMs > 0) {
        $sql .= " AND (last_crawled IS NULL OR (CASE WHEN last_crawled < 100000000000 THEN last_crawled * 1000 ELSE last_crawled END) < :cooldown_threshold)";
        $params[':cooldown_threshold'] = $cooldownThreshold;
    }

    $stmt = $db->query($sql, $params);
    $affected = intval($stmt->rowCount());

    if ($affected > 0) {
        json_response([
            'success' => true,
            'claimed' => true,
            'reason' => 'claimed',
            'locked_by' => $deviceId,
            'locked_until' => $lockedUntil,
            'server_time_ms' => $nowMs,
        ]);
    }

    // Inspect why claim did not succeed.
    $checkStmt = $db->query(
        "SELECT id, url, last_crawled, crawl_locked_by, crawl_locked_until
         FROM yn_sources
         WHERE {$whereSql}
         LIMIT 1",
        $matchParams
    );
    $row = $checkStmt->fetch();

    if (!$row) {
        json_response([
            'success' => true,
            'claimed' => false,
            'reason' => 'not_found',
            'server_time_ms' => $nowMs,
        ]);
    }

    $existingLockBy = $row['crawl_locked_by'] ?? null;
    $existingLockUntil = isset($row['crawl_locked_until']) ? intval($row['crawl_locked_until']) : 0;
    $existingLastCrawled = isset($row['last_crawled']) && $row['last_crawled'] !== null
        ? normalize_crawl_timestamp_ms(intval($row['last_crawled']))
        : null;

    $reason = 'not_claimed';
    if (!empty($existingLockBy) && $existingLockBy !== $deviceId && $existingLockUntil >= $nowMs) {
        $reason = 'locked_by_other';
    } elseif ($cooldownMs > 0 && $existingLastCrawled !== null && $existingLastCrawled >= $cooldownThreshold) {
        $reason = 'recently_crawled';
    }

    json_response([
        'success' => true,
        'claimed' => false,
        'reason' => $reason,
        'locked_by' => $existingLockBy,
        'locked_until' => $existingLockUntil > 0 ? $existingLockUntil : null,
        'last_crawled' => $existingLastCrawled,
        'server_time_ms' => $nowMs,
    ]);
} catch (Exception $e) {
    error_log('Claim crawl error: ' . $e->getMessage());
    json_response(['success' => false, 'error' => 'Failed to claim crawl lock', 'details' => $e->getMessage()], 500);
}
