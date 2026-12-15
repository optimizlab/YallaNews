-- Add preferred_language column to yn_users
ALTER TABLE `yn_users` ADD COLUMN `preferred_language` VARCHAR(8) NOT NULL DEFAULT 'ar' AFTER `phone_number`;
-- Backfill existing users with default language
UPDATE `yn_users` SET `preferred_language` = 'ar' WHERE `preferred_language` IS NULL OR `preferred_language` = '';
