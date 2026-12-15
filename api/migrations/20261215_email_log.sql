-- Email log table: tracks every outbound email (welcome, marketing, thanks, custom)
CREATE TABLE IF NOT EXISTS `yn_email_log` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id` VARCHAR(64) DEFAULT NULL COMMENT 'id of user who triggered the email (signup user, or null for system)',
  `recipient_email` VARCHAR(255) NOT NULL,
  `email_type` VARCHAR(32) NOT NULL DEFAULT 'welcome' COMMENT 'welcome, marketing, thanks, custom',
  `subject` VARCHAR(255) NOT NULL,
  `status` VARCHAR(16) NOT NULL DEFAULT 'sent' COMMENT 'sent or failed',
  `error_message` TEXT DEFAULT NULL COMMENT 'SMTP/mail() error text when failed',
  `language` VARCHAR(8) DEFAULT NULL COMMENT 'ar, en, fr, tr',
  `sent_at` TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_email_user` (`user_id`),
  KEY `idx_email_sent_at` (`sent_at`),
  KEY `idx_email_status` (`status`),
  KEY `idx_email_recipient` (`recipient_email`),
  KEY `idx_email_type` (`email_type`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
