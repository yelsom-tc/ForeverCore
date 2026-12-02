-- Companion bots (wow-midnight-server): optional externally generated behaviour/chat data.
-- Both tables may stay empty; bots then fall back to built-in personality and chat lines.
-- Read by pbot_intent.cpp (profiles) and pbot_social.cpp (lines).
CREATE TABLE IF NOT EXISTS `pbot_llm_profiles` (
  `guid`     BIGINT UNSIGNED NOT NULL,
  `deliver`  FLOAT NOT NULL DEFAULT 1,
  `advance`  FLOAT NOT NULL DEFAULT 1,
  `takework` FLOAT NOT NULL DEFAULT 1,
  `supply`   FLOAT NOT NULL DEFAULT 1,
  `gather`   FLOAT NOT NULL DEFAULT 1,
  `explore`  FLOAT NOT NULL DEFAULT 1,
  PRIMARY KEY (`guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `pbot_llm_lines` (
  `id`    INT UNSIGNED NOT NULL AUTO_INCREMENT,
  `kind`  VARCHAR(16)  NOT NULL DEFAULT 'pending',
  `event` VARCHAR(64)  NOT NULL DEFAULT '',
  `mood`  VARCHAR(32)  NOT NULL DEFAULT '',
  `band`  INT UNSIGNED NOT NULL DEFAULT 0,
  `text`  TEXT         NOT NULL,
  PRIMARY KEY (`id`),
  KEY `idx_kind` (`kind`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
