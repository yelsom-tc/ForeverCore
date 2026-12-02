-- Companion bots (wow-midnight-server): custom RBAC permissions for the .bot / .pbot commands.
-- Linked to role 195 (Player, security level 0) so every account can use companions.
-- (.pbot world ... uses the stock RBAC_PERM_COMMAND_SERVER and needs an admin account.)
DELETE FROM `rbac_linked_permissions` WHERE `linkedId` IN (1000,1001,1002,1010,1011,1012);
DELETE FROM `rbac_permissions` WHERE `id` IN (1000,1001,1002,1010,1011,1012);
INSERT INTO `rbac_permissions` (`id`, `name`) VALUES
(1000, 'Command: bot add'),
(1001, 'Command: bot remove'),
(1002, 'Command: bot info'),
(1010, 'Command: pbot spawn'),
(1011, 'Command: pbot dismiss / retire'),
(1012, 'Command: pbot list');
INSERT INTO `rbac_linked_permissions` (`id`, `linkedId`) VALUES
(195, 1000), (195, 1001), (195, 1002),
(195, 1010), (195, 1011), (195, 1012);
