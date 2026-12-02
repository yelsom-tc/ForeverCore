-- Companion bots (wow-midnight-server): roster of persistent companion bots.
-- Read/written by PbotMgr (src/server/scripts/Custom/Bots/pbot_mgr.cpp).
CREATE TABLE IF NOT EXISTS `pbot_roster` (
  `bot_guid`   BIGINT UNSIGNED  NOT NULL,
  `owner_guid` BIGINT UNSIGNED  NOT NULL,
  `account_id` INT UNSIGNED     NOT NULL,
  `class`      TINYINT UNSIGNED NOT NULL,
  PRIMARY KEY (`bot_guid`),
  KEY `idx_owner` (`owner_guid`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
