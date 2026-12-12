-- Run ONCE in phpMyAdmin on the existing database (adds Phase 2 tables/columns).
ALTER TABLE users ADD COLUMN push_topic VARCHAR(64) NULL AFTER password_hash;

CREATE TABLE events (
  id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
  user_id INT UNSIGNED NOT NULL,
  device_id CHAR(36) NOT NULL,
  type VARCHAR(20) NOT NULL DEFAULT 'motion',
  snapshot_path VARCHAR(120) NULL,
  created_at DATETIME NOT NULL,
  KEY (user_id, id),
  KEY (device_id, id),
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;
