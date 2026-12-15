<?php
require_once __DIR__ . '/../helpers.php';
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../helpers/email.php';

check_rate_limit('signup:' . get_client_ip(), 5, 600);

$data = get_json_input();

$email = filter_var(sanitize_string($data['email'] ?? '', 255), FILTER_SANITIZE_EMAIL);
$password = $data['password'] ?? null;
$displayName = sanitize_string($data['displayName'] ?? $data['username'] ?? '', 255);
$photoUrl = filter_var(sanitize_string($data['photoUrl'] ?? '', 512), FILTER_SANITIZE_URL);
$phoneNumber = sanitize_string($data['phoneNumber'] ?? '', 32);
$language = sanitize_string($data['language'] ?? $data['preferred_language'] ?? YN_DEFAULT_LANGUAGE, 8);

validate_required(['email' => $email, 'password' => $password, 'displayName' => $displayName]);

if (!filter_var($email, FILTER_VALIDATE_EMAIL)) {
    json_response(['success' => false, 'error' => 'Invalid email format'], 400);
}

if (strlen($password) < 8) {
    json_response(['success' => false, 'error' => 'Password must be at least 8 characters'], 400);
}

try {
    $db = Database::getInstance();

    $sql = "SELECT id FROM yn_users WHERE email = ?";
    $stmt = $db->query($sql, [$email]);
    if ($stmt->fetch()) {
        json_response(['success' => false, 'error' => 'Email already exists'], 409);
    }

    $passwordHash = password_hash($password, PASSWORD_DEFAULT);
    $userId = generate_secure_id('user_');
    $authToken = bin2hex(random_bytes(32));

    // Insert user with token (auth_token column added via login migration or existing)
    try {
        $sql = "INSERT INTO yn_users (id, email, display_name, photo_url, phone_number, preferred_language, password_hash, role, auth_token, created_at) 
                VALUES (?, ?, ?, ?, ?, ?, ?, 'user', ?, NOW())";
        $db->query($sql, [$userId, $email, $displayName, $photoUrl, $phoneNumber, $language, $passwordHash, $authToken]);
    } catch (Exception $colErr) {
        // preferred_language or auth_token column may not exist yet — insert without them
        try {
            $sql = "INSERT INTO yn_users (id, email, display_name, photo_url, phone_number, password_hash, role, created_at) 
                    VALUES (?, ?, ?, ?, ?, ?, 'user', NOW())";
            $db->query($sql, [$userId, $email, $displayName, $photoUrl, $phoneNumber, $passwordHash]);
        } catch (Exception $e2) {
            json_response(['success' => false, 'error' => 'Signup failed'], 500);
        }
        try {
            $db->query("UPDATE yn_users SET auth_token = ? WHERE id = ?", [$authToken, $userId]);
        } catch (Exception $e3) { $authToken = null; }
        try {
            $db->query("UPDATE yn_users SET preferred_language = ? WHERE id = ?", [$language, $userId]);
        } catch (Exception $e4) { /* column may not exist */ }
    }

    session_regenerate_id(true);
    $_SESSION['user_id'] = $userId;
    $_SESSION['role'] = 'user';

    // Send onboarding emails (welcome, marketing, thanks) in the user's preferred language.
    // Failures are logged but never block signup.
    try {
        send_onboarding_emails($email, $displayName, $language, $userId, true, true);
    } catch (\Throwable $e) {
        error_log('Onboarding email error: ' . $e->getMessage());
    }

    json_response([
        'success' => true,
        'token'   => $authToken,
        'user' => [
            'id' => $userId,
            'email' => $email,
            'displayName' => $displayName,
            'photoUrl' => $photoUrl,
            'phoneNumber' => $phoneNumber,
            'language' => $language,
            'role' => 'user'
        ]
    ]);

} catch (Exception $e) {
    error_log('Signup error: ' . $e->getMessage());
    json_response(['success' => false, 'error' => 'Signup failed'], 500);
}
?>
