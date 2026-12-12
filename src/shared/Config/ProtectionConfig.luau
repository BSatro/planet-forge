--!strict
-- ProtectionConfig — owner: Live Gameplay (Base Protection System, 2026-12-07). Pure data, no Instances, no clock.
-- Base protection: while a player's base is protected, others cannot damage their colony (SettlementService asks
-- ProtectionService on EVERY damage attempt; the colony replaced the economy structures on 2026-12-09). Brand-new
-- players are "newbies" for NEWBIE_DURATION: they can neither attack nor be attacked, even in a war zone.
-- "Level" below is the planet card's LV (profile.level, EconomyService, 1..50): the planet STAGE only goes 0..4, so
-- a stage 5 / 15 threshold could never be reached.
local ProtectionConfig = {}

ProtectionConfig.DEFAULT_DURATION = 60 -- seconds after login or after a raid ends
ProtectionConfig.LEVEL5_DURATION = 75 -- seconds from planet level LEVEL5_THRESHOLD
ProtectionConfig.LEVEL15_DURATION = 90 -- seconds from planet level LEVEL15_THRESHOLD
ProtectionConfig.NEWBIE_DURATION = 600 -- 10 minutes for brand-new players
ProtectionConfig.ROBUX_DURATION = 90 -- seconds when Robux protection is bought
ProtectionConfig.MAX_STAGE_FOR_NEWBIE = 0 -- newbie protection only while the planet stage == 0

ProtectionConfig.LEVEL5_THRESHOLD = 5
ProtectionConfig.LEVEL15_THRESHOLD = 15

-- MonetizationConfig.PRODUCTS key of the Robux protection product (productId nil = not on sale, never shown)
ProtectionConfig.ROBUX_PRODUCT_KEY = "Protection90s"

-- Remotes
ProtectionConfig.REMOTE_REQUEST = "Protection_Request" -- {requestId, action = "getState" | "buyRobux"}
ProtectionConfig.REMOTE_RESULT = "Action_Result" -- the existing result remote

-- Server loop: expiry signals + the replicated PF_ProtectedUntil / PF_NewbieUntil attributes
ProtectionConfig.TICK = 1

return ProtectionConfig
