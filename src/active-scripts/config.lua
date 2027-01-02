--[[
    DCS CROSSFIRE MISSION CONFIG FILE

    This file allows you to edit how the mission responds, how AI behaves depending on multiple variables.

    Not all settings are editable from this file, some are hardcoded to ensure mission stability.

    Some values contain *, this symbol represents multiplication.
    Ex: 5*60 = 300 seconds, or 5 minutes.

    Do not remove the commas at the end of each line. For example:
        enable = true,  <--- comma must be here
    Refer to the comments for details on each field
    Comments start with "--"

    It is recommended to use a code editor such as VSCode, Notepad++, Sublime Text, etc. to edit this file.
]]
-- (value)
Config = {
    -- (int) config version should not be edited unless comprehensively understood
    _config_file_version = 6,
    -- (int) mission version should not be edited unless comprehensively understood
    _mission_version = 7,
    -- (bool) development setting, set to false to prevent the mission from loading
    -- this config (will use default values instead)
    _enable_external_config = false,

    -- (table)
    persistence = {
        -- (bool) enables or not persistence, has authority over everything below in
        -- this section
        enable =  true,
        -- (int) (seconds) interval at which the mission state is saved You can use
        -- fixed values or multiplications like above 51 seconds is used to avoid
        -- multiples of 15 to reduce lag spikes
        save_interval = 4*51,

        -- (string) this is your Saves directory in Saved Games save_dir =
        -- "Missions/Saves/Crossfire Syrian Resolve v5/", If you would like to create a
        -- new mission, simple change the last folder name
        save_dir = "Missions/Saves/",

        -- (string) save dir suffix, do not change unless you know what you are doing, this is used to differentiate between eras
        save_dir_suffix = "",

        -- (string) this is the name of the mission file
        save_file = "mission.json",
        -- (string) this is the name of user data only file, note that this only saves
        -- user xp and rank
        user_data_file = "user_data.json",

        -- (bool) enables/disables CTLD placed asset persistence
        enable_ctld_persistence = true,

        -- scenario_selected is no longer used. Theatre is auto-detected from env.mission.theatre;
    },

    -- (table) server-only behaviours
    server = {
        -- (bool) when a coalition wins, delete the mission
        -- progress save file (user XP/rank data is kept) and restart the mission.
        -- Intended for dedicated servers running the mission on a loop.
        reset_on_mission_end = false,

        -- (int) (seconds) delay between the win announcement and the restart, so
        -- players can read the result before the mission reloads
        reset_delay = 60,
    },

    -- (table)
    era_system = {

        -- (table<enum>) Eras should not be edited unless comprehensively understood. Changing this without following the proper procedure will break the mission.
        -- REQUIRES MISSION RESTART. You can choose one or more eras to be active in the mission.
        -- "WW2" -1947
        -- "Early Cold War" 1947-1969
        -- "Late Cold War" 1969-1989
        -- "Modern" 1989-
        eras_selected = {Eras.MODERN},

        -- (table<string,table<string>>) Per coalition aircraft whitelist. When a
        -- coalition list is empty, that coalition considers all era-appropriate
        -- modules flyable. To restrict a coalition to a specific set of aircraft,
        -- list them explicitly by type name. This affects AI too, be careful.
        -- Only aircraft valid in the selected era(s) are kept.
        enabled_aircraft = {
            -- (table<string>) example: { "MiG-29S", "Su-27", "Su-25T", "Mi-24P", }
            red_coalition = {},
            -- (table<string>) example: { "FA-18C_hornet", "F-15ESE", "F-16C_50", "A-10C_2", }
            blue_coalition = {},
        },

        -- (table<string>)
        restricted_weapons = {
            "weapons.bombs.RN-24",
            "weapons.bombs.RN-28"
        },

        -- (table<enum,table<enum>>) Country composition used when
        -- generating ground units for each coalition. The values are country ids (https://wiki.hoggitworld.com/view/DCS_enum_country)
        coalition_selector = {
            -- (table<enum>) BLU COALITION, NATO MIX
            [coalition.side.BLUE] = { country.id["USA"], country.id["UK"], country.id["FRANCE"], country.id["GERMANY"], country.id["ITALY"] },
            -- (table<enum>) RED COALITION Russia only
            [coalition.side.RED] = {country.id["RUSSIA"]},
        },
        -- (table<enum,table<enum>>) REQUIRES MISSION RESTART. Disable certain zone types for certain eras.
        -- Select from: "SAMSITE", "EWSITE", "FARP", "AIRBASE", "LOGISTICS", "STRONGPOINT", "COMMS"
        disable_zone_types_for_era = {
            -- (table<enum>)
            [Eras.WW2]          = { ZoneTypes.SAMSITE, ZoneTypes.EWSITE, ZoneTypes.FARP, ZoneTypes.ROADBASE},
            -- (table<enum>)
            [Eras.EARLYCOLDWAR] = { ZoneTypes.SAMSITE },
            [Eras.LATECOLDWAR] = {},
            [Eras.MODERN] = {},
        },

        -- (table<int,int>) Approximate number of ground units to spawn per zone, keyed
        -- by zone tier (1..4). Airbases are handled separately (see
        -- airbase_tier1_units below).
        units_per_tier = {
            -- (int) level 1: ~2 units (1 infantry + 1 truck); airbases override to ~5 (see
            -- airbase_tier1_units)
            [1] = 2,
            -- (int) level 2: ~6 units
            [2] = 6,
            -- (int) level 3: ~10 units
            [3] = 10,
            -- (int) level 4: ~15 units
            [4] = 15,
        },
        -- (int) number of ground units used for a level 1 airbase zone (overrides
        -- units_per_tier[1] for airbases)
        airbase_tier1_units = 6,
        -- (number) fractional +/- variance applied to per-zone unit counts so groups
        -- are not identical every spawn (0.2 = +/-20%)
        composition_randomness = 0.1,
    },
    -- (table)
    operations = {
        -- (int) (seconds)
        recon_duration = 120,
        -- (int) (meters)
        recon_distance_from_zone = 20000,
        -- (int) (meters) undiscovered enemy zones farther than this from every friendly
        -- zone are offered as deep recon recon instead of recon
        deep_recon_min_depth = 60*1000,
        -- (int) (seconds)
        cap_duration = 8*60,
        -- (int) (meters)
        cap_max_radius_from_zone = 28*1000,
        -- (int) (meters)
        max_distance_to_frontline_for_airdrops = 100*1000,
        -- (int) (meters) distance from downed pilot required to complete rescue
        csar_rescue_radius = 50,
        -- (int) number of aircraft/helicopters to destroy to complete INTERCEPT
        intercept_required_kills = 2,
        -- (int) (meters) max distance from friendly zone to enemy zone for INTERCEPT
        -- to be proposed
        intercept_max_distance_to_enemy = 200*1000,
        -- (table<string>) unit attributes that make them valid SEAD targets
        attributes_for_SEAD_targeting = { 'SAM SR', 'SAM TR', 'IR Guided SAM', 'EWR' },
        -- (int) (seconds) runtime-only runway disable duration
        runway_destroyed_duration = 60*60,
        -- (int) (meters) bombs released within this distance of a working runway are
        -- followed to their impact point, so guided and lofted bombs can close a runway
        runway_bomb_tracking_range = 50*1000,

        -- (int) (meters)
        reinforcement_max_range = 50*1000,
        -- (int) (meters) AI reinforcement helicopters will only upgrade a target
        -- zone if it lies within this distance of the frontline. Keeps
        -- reinforcements near the fighting instead of upgrading deep rear zones.
        reinforcement_max_distance_to_frontline = 60*1000,
        -- (int) supplies required to upgrade a zone via AIRDROP / REINFORCEMENT, taken
        -- from the supply containers delivered in the zone
        upgrade_required_supplies = 300,

        -- (table)
        strategic_airlift = {
            -- (bool)
            enabled = true,
            -- (number) (meters) packed object is considered boarded when above this AGL
            -- threshold
            boarded_object_height_agl = 0.5,
            -- (int) (seconds) hold near destination before completion
            stage_hold_duration = 45,
            -- (int) supplies granted to the destination area when strategic airlift
            -- completes
            completion_supply_bonus = 900,
            -- (int) random variance applied to the completion supply bonus
            completion_supply_bonus_variance = 150,

            -- (int)
            min_manifest_items = 3,
            -- (int)
            max_manifest_items = 6,
            -- (table)
            category_weights = {
                -- (int)
                troops = 35,
                -- (int)
                crates = 40,
                -- (int)
                vehicles = 25,
            },
            -- (int) avoids very heavy/slow manifests for this operation type
            max_vehicle_crates_required = 3,



            -- (int)
            min_route_distance = 20*1000,
            -- (int)
            max_route_distance = 200*1000,

            -- (int)
            seconds_per_km = 65,
            -- (int)
            min_time = 20*60,
            -- (int)
            max_time = 90*60,
            -- (int)
            supplies_per_asset = 180,
            -- (int)
            base_xp = 1200,
            -- (int)
            xp_per_km = 2,
        },

        -- (table) ESCORT operations: protect a friendly flight until it lands
        -- at a friendly base with every aircraft alive.
        escort = {
            -- (bool)
            enabled = true,
            -- (table<string>) flights that can be escorted. Matched against the
            -- AI task type of queued AI flights and against the operation type of
            -- active player operations (CAS/SEAD match both).
            allowed_task_types = {
                AITaskTypes.SEAD,
                AITaskTypes.CAS,
                AITaskTypes.RECON,

                OperationTypes.REINFORCEMENT,
                OperationTypes.STRATEGIC_AIRLIFT,
                OperationTypes.CAS,
                OperationTypes.CSAR,
                OperationTypes.RECON,
                OperationTypes.DEEP_RECON,
                OperationTypes.RUNWAY_BOMBING,
                OperationTypes.SEAD,
                OperationTypes.DEAD,
                OperationTypes.STRIKE,

            },
            -- (int) (seconds) interval of the bearing/range/altitude report
            tracker_interval = 30,
            -- (int) (seconds) an AI flight launching sooner than this is not offered
            min_lead_time = 3*60,
            -- (int) XP reward range, multiplied by 100
            min_xp = 10,
            -- (int)
            max_xp = 14,
        },

        -- (int) (seconds) this is to set a cooldown for generating operations
        operation_refresh_time = 30,

        -- (table) penalty applied to players who leave/cancel an operation. While
        -- on timeout they cannot start or join another operation.
        leave_timeout = {
            -- (bool) enable the leave timeout penalty
            enabled = true,
            -- (int) (seconds) how long the player is blocked after leaving an operation
            duration = 10*60,
        },


        -- (table<enum,table<string>>)
        aircraft_filter = {
            -- (table<string>)
            [OperationTypes.CSAR] = {
                "UH-1H",
                "Mi-8MT",
                "Mi-24P",
                "CH-47Fbl1",
                "SA342L",
                "SA342M",
                "SA342Mistral",
                "SA342Minigun",
                "UH-60L",
            },
            -- (table<string>)
            [OperationTypes.AIRDROP] = {
                "C-130J-30",
            },
            -- (table<string>)
            [OperationTypes.STRATEGIC_AIRLIFT] = {
                "C-130J-30",
            },
            -- (table<string>)
            [OperationTypes.REINFORCEMENT] = {
                "CH-47Fbl1",
                "UH-1H",
                "Mi-8MT",
                "Mi-24P",
                "SA342L",
                "SA342M",
                "SA342Mistral",
                "SA342Minigun",
                "UH-60L",
            },
            -- (table<string>)
            [OperationTypes.CAS] = {
                "F-14BU",
                "A-10C_2",
                "Su-25T",
                "AV8BNA",
                "F-15ESE",
                "F-16C_50",
                "FA-18C_hornet",
                "M-2000C",
                "F-14A-135-GR",
                "JF-17",
                "AH-64D_BLK_II",
                "Ka-50",
                "Ka-50_3",
                "Mi-24P",
                "Mi-8MT",
                "SA342L",
                "SA342M",
                "Su-25",
                "A-10A",
                "AJS37",
                "F-5E-3",
                "F-5E-3_FC",
                "F-4E-45MC",
                "F-100D",
                "Mirage-F1CE",
                "Mirage-F1EE",
                "MiG-21Bis",
                "L-39ZA",
                "C-101CC",
                "MB-339A",
                "MB-339APAN",
                "P-47D-30",
                "P-47D-40",
                "P-51D",
                "P-51D-30-NA",
                "F4U-1D",
                "F4U-1D_CW",
                "FW-190A8",
                "FW-190D9",
                "Bf-109K-4",
                "SpitfireLFMkIX",
                "SpitfireLFMkIXCW",
                "MosquitoFBMkVI",
                "I-16",
                "La-7",
            },
            -- (table<string>)
            [OperationTypes.DEAD] = {
                "A-10C_2",
                "Su-25T",
                "F-15ESE",
                "F-16C_50",
                "FA-18C_hornet",
                "M-2000C",
                "AV8BNA",
                "Ka-50",
                "Ka-50_3",
                "JF-17",
                "Su-25",
                "A-10A",
                "AJS37",
                "F-4E-45MC",
                "Mirage-F1CE",
                "Mirage-F1EE",
            },
            -- (table<string>)
            [OperationTypes.STRIKE] = {
                "F-14BU",
                "A-10C_2",
                "Su-25T",
                "F-15ESE",
                "F-16C_50",
                "FA-18C_hornet",
                "M-2000C",
                "AV8BNA",
                "Ka-50",
                "Ka-50_3",
                "JF-17",
                "AH-64D_BLK_II",
                "Su-25",
                "A-10A",
                "AJS37",
                "F-5E-3",
                "F-5E-3_FC",
                "F-4E-45MC",
                "F-100D",
                "Mirage-F1CE",
                "Mirage-F1EE",
                "L-39ZA",
                "C-101CC",
                "MB-339A",
                "MB-339APAN",
                "P-47D-30",
                "P-47D-40",
                "P-51D",
                "P-51D-30-NA",
                "F4U-1D",
                "F4U-1D_CW",
                "FW-190A8",
                "FW-190D9",
                "Bf-109K-4",
                "SpitfireLFMkIX",
                "SpitfireLFMkIXCW",
                "MosquitoFBMkVI",
                "I-16",
                "La-7",
            },
            -- (table<string>)
            [OperationTypes.RUNWAY_BOMBING] = {
                "F-14BU",
                "F-14A-135-GR",
                "F-14B",
                "M-2000C",
                "F-15ESE",
                "F-16C_50",
                "FA-18C_hornet",
                "AJS37",
                "JF-17",
                "AV8BNA",
                "F-100D",
                "F-4E-45MC",
                "Mirage-F1CE",
                "Mirage-F1EE",
                "A-10A",
                "Su-25",
                "MosquitoFBMkVI",
                "P-47D-30",
                "P-47D-40",
            },
            -- (table<string>)
            [OperationTypes.CAP] = {
                "F-14BU",
                "F-15C",
                "F-15ESE",
                "F-16C_50",
                "FA-18C_hornet",
                "M-2000C",
                "F-14A-135-GR",
                "F-14B",
                "MiG-29A",
                "JF-17",
                "MiG-21Bis",
                "MiG-19P",
                "MiG-15bis",
                "MiG-15bis_FC",
                "F-5E-3",
                "F-5E-3_FC",
                "F-4E-45MC",
                "F-86F Sabre",
                "F-86F_FC",
                "F-100D",
                "Mirage-F1CE",
                "Mirage-F1EE",
                "P-51D",
                "P-51D-30-NA",
                "TF-51D",
                "P-47D-30",
                "P-47D-40",
                "F4U-1D",
                "F4U-1D_CW",
                "FW-190A8",
                "FW-190D9",
                "Bf-109K-4",
                "SpitfireLFMkIX",
                "SpitfireLFMkIXCW",
                "MosquitoFBMkVI",
                "I-16",
                "La-7",
            },
            -- (table<string>)
            [OperationTypes.INTERCEPT] = {
                "F-14BU",
                "F-15C",
                "F-15ESE",
                "F-16C_50",
                "FA-18C_hornet",
                "M-2000C",
                "F-14A-135-GR",
                "F-14B",
                "MiG-29A",
                "JF-17",
                "MiG-21Bis",
                "MiG-19P",
                "MiG-15bis",
                "MiG-15bis_FC",
                "F-5E-3",
                "F-5E-3_FC",
                "F-4E-45MC",
                "F-86F Sabre",
                "F-86F_FC",
                "F-100D",
                "Mirage-F1CE",
                "Mirage-F1EE",
                "P-51D",
                "P-51D-30-NA",
                "TF-51D",
                "P-47D-30",
                "P-47D-40",
                "F4U-1D",
                "F4U-1D_CW",
                "FW-190A8",
                "FW-190D9",
                "Bf-109K-4",
                "SpitfireLFMkIX",
                "SpitfireLFMkIXCW",
                "I-16",
                "La-7",
            },
            -- (table<string>)
            [OperationTypes.SEAD] = {
                "F-16C_50",
                "FA-18C_hornet",
                "A-10C_2",
                "Su-25T",
                "AJS37",
                "JF-17",
                "AV8BNA",
                "Su-25",
                "A-10A",
                "F-4E-45MC",
                "Mirage-F1CE",
                "Mirage-F1EE",
            },
        },
        -- (int) maximum number of players (including leader) in a joint operation
        joint_op_max_members = 8,
    },
    -- (bool) enables/disables the Jupiter command system
    jupiter_enabled = true,
    -- (string) password required before the -, example password = "12" then the
    -- command is 12-discover
    jupiter_password = "",

    -- (table) server status and script timings written to dcs.log. Timing needs "os" de-sanitized in
    -- MissionScripting.lua (for os.clock), without it calls are counted but not timed
    profiler = {
        -- (bool) enables/disables the profiler, has authority over everything below in
        -- this section. When off, timer.scheduleFunction and world.addEventHandler are not touched
        enable = true,
        -- (int) (seconds) interval between two status lines in dcs.log (units per side,
        -- aircraft, statics, script memory, weapons in the air, busiest timers and handlers)
        interval = 60,
        -- (bool) count and time every timer and event handler, for the status line and the
        -- Jupiter "-profiler" report ("-profiler reset" zeroes it). Costs two clock reads per call.
        -- MIST's own 0.01 s main loop (and what mist.scheduleFunction runs) is not timed
        timing = true,
        -- (int) number of entries listed in the "-profiler" report
        top_n = 20,
        -- (bool) periodically log the biggest tables the scripts hold and how much they grew,
        -- to find memory leaks. Walks every table in small slices, leave off unless needed
        census = false,
        -- (int) (seconds) interval between two censuses
        census_interval = 15*60,
    },

    -- (bool) prevents or not air spawns for players
    allow_air_spawn = true,
    -- (bool) enables/disables the slot blocker system to prevent players spawning
    -- in enemy airbases, this should be left disabled as contructed FARPS depend on this.
    enable_slot_blocker = false,
    -- (bool) this does not disable/enable the system, but stocks will be nearly
    -- unlimited if disabled
    enable_warehouse = true,
    -- (bool) this will enable/disable resupply aircrafts, this will make the
    -- misison significantly harder
    allow_resupply = true,

    -- (int) multiplier for redfor only warehouse stocks
    red_stock_multiplier = 5,
    -- (int) multiplier for blufor only warehouse stocks
    blue_stock_multiplier = 1,

    -- (bool) enables/disables AI payload checks, this will prevent AI from
    -- spawning with no weapons You must turn this off if you change AI aircraft
    -- loadouts. Alternatively, you can edit the loadouts in the WarehouseManager
    -- to match your custom loadouts.
    enable_ai_payload_checks = true,

    -- (int) (meters) a zone is on the forward edge only if its nearest enemy zone lies within this range
    frontline_contact_range = 80000,

    -- (table) Auto scaling of warehouse stocks to the number of active
    -- players. When enabled generated weapon quantities are multiplied by the
    -- live player count so a busy server keeps more stock and a quiet one keeps
    -- less. When disabled stocks are generated for a single player (scale
    -- 1).
    auto_scaling = {
        -- (bool) on/off switch for player-count based stock scaling
        enable = true,
        -- (int) never scale below this many players' worth of stock
        min_users = 1,
        -- (int) cap the scaling so a full server cannot explode stock
        max_users = 16,
        -- (int) players represented by one "unit" of base stock (1 = linear per
        -- player)
        users_per_unit = 1,
    },

    -- (int) (seconds)
    cooldown_before_capture_attempt = 10*60,
    -- (int) (%) Every minute, subject to various checks and conditions
    retry_capture_chance = 50,
    -- (int) (%) for every minute
    reinforcement_chance = 2,

    -- (table) AI reinforcement options when the map has several
    -- separate frontlines. Targets on a front with no reinforcement inbound are
    -- served first, so every front gets reinforced.
    ai_reinforcement = {
        -- (int) max AI reinforcements active at once per coalition with a single
        -- front. With several fronts the limit rises to one per front, up to
        -- max_active_upper_bound.
        max_active = 2,
        -- (int) hard upper limit of active AI reinforcements per coalition, whatever
        -- the number of fronts
        max_active_upper_bound = 4,
        -- (int) (meters) a logistics zone only sends a reinforcement to a target
        -- within this distance, 0 = no limit
        max_travel_distance = 80*1000,
        -- (int) (meters) distance in meters that decides whether two frontline segments
        -- belong to the same front
        front_join_distance = 40*1000,
    },

    -- (int) (seconds) periodic resupply aircraft time interval
    std_resupply_time = 45*60,
    -- (bool) enables/disables random resupply types, if disabled only INITIAL
    -- resupplies will arrive INITIAL resupply is equivalent to what the warehouses
    -- were given at mission start
    random_resupply_types = true,

    -- (table)
    supplies = {
        -- (int) starting supplies per zone (only for Airbases and FARPs)
        initial_stock = 1000,
        -- (int) supplies gained per minute from each alive ammo depot in logistics
        -- zones
        supplies_income = 20,
        -- (int) supplies gained when capturing an enemy zone
        supplies_looted_on_destroyed = 500,
        -- (int) (+/-) supplies variance when capturing an enemy zone
        supplies_looted_on_destroyed_variance = 200,

        -- (table)
        resupply_costs = {

            -- (int) Full initial warehouse stock restoration
            INITIAL = 8000,
            -- (int) FARP complete resupply
            FARP = 3000,
            -- (int) ROADBASE complete resupply
            ROADBASE = 3000,

            -- (int) Air-to-air focused aircraft
            AA_AIRCRAFT = 1400,
            -- (int) Air-to-ground focused aircraft
            AG_AIRCRAFT = 1400,
            -- (int) Air-to-ground focused VSTOL aircraft
            VSTOL_AIRCRAFT = 1400,
            -- (int) Air-to-ground focused STOL aircraft
            STOL_AIRCRAFT = 1400,
            -- (int) Multirole aircraft
            MULTIROLE_AIRCRAFT = 1700,
            -- (int) Reconnaissance aircraft
            RECON_AIRCRAFT = 600,
            -- (int) Transport/utility aircraft
            CARGO_AIRCRAFT = 500,
            -- (int) NOT YET ADDED. Attack helicopters
            ATTACK_HELICOPTER = 700,
            -- (int) Transport/logistics helicopters
            LOGISTICS_HELICOPTER = 300,


            -- (int) AIM-120, AIM-54, etc.
            AIR_AIR_LONG_RANGE = 1600,
            -- (int) AIM-9, R-73, etc.
            AIR_AIR_SHORT_RANGE = 600,

            -- (int) AGM-65, Hellfire, etc.
            AIR_GROUND_GUIDED_MISSILES = 1800,
            -- (int) GBU-12, GBU-38, etc.
            AIR_GROUND_GUIDED_BOMBS = 1400,
            -- (int) Mk-82, Mk-84, etc.
            AIR_GROUND_BOMBS = 250,
            -- (int) Hydra, S-8, etc.
            AIR_GROUND_ROCKETS = 150,

            -- (int) NOT YET ADDED. External fuel/drop tanks
            FUEL_TANKS = 600,

            -- (int) Jamming pods, countermeasures
            ECM = 3500,
            -- (int) Targeting pods, misc equipment
            TGP_MISC = 3000,
        },
        -- (table)
        tasking_costs = {
            -- (int)
            JTAC = 400,
            -- (int)
            CAS = 1200,
            -- (int)
            SEAD = 1500,
            -- (int)
            STRIKE = 1300,
            -- (int)
            CAP = 800,
            -- (int)
            AWACS = 500,
            -- (int)
            TANKER = 500,
            -- (int)
            RECON = 350,
            -- (int)
            CAPTURE_HELO = 400,
            -- (int)
            NAVAL_STRIKE = 4500
        },
        -- (int) Logistcs zones produce supplies at a faster rate than other zones, this is the multiplier
        logistics_mult = 2,
    },

    -- (table)
    reward_system = {
        -- (bool) completely enables/disables the reward system
        enable = true,
        -- (int)
        xp_per_aircraft_destroyed = 100,
        -- (int)
        xp_per_helicopter_destroyed = 75,
        -- (int)
        xp_per_infantry_kill = 5,
        -- (int)
        xp_per_vehicle_destroyed = 15,
        -- (int)
        xp_per_sam_destroyed = 50,
        -- (int)
        xp_per_ship_sunk = 300,
        -- (int)
        xp_per_intel_report = 50,
        -- (int) awarded to the helicopter player who captures a neutral zone by landing in it
        xp_per_zone_captured = 800,
        -- (int) (seconds) the time the player has to stay on the ground to be rewarded
        landing_time = 15,
        -- (number) (fraction) portion of unclaimed XP awarded on ejection (0.20 =
        -- 20%), set to 0 to disable
        eject_xp_payout = 0.20,

        -- (int)
        xp_lost_per_kill_fatricide = 1000,

        -- (int)
        naval_stike_xp_required = 8000,

        -- (number) Joint operation reward bonuses (%) bonus to XP and tokens when
        -- playing joint operations (multiplier applied to XP)
        joint_op_xp_bonus = 0.25,

        -- (table<enum,int>)
        xp_required = {
            -- (int)
            [AITaskTypes.JTAC]           = 0,
            -- (int)
            [AITaskTypes.RECON]          = 2000,
            -- (int)
            [AITaskTypes.CAP]            = 5000,
            -- (int) (Major milestone)
            [AITaskTypes.CAS]            = 10000,
            -- (int) Technical Sergeant
            [AITaskTypes.TANKER]         = 12000,
            -- (int)
            [AITaskTypes.STRIKE]         = 15000,
            -- (int) ~25 hours
            [AITaskTypes.SEAD]           = 20000,
            -- (int)
            [AITaskTypes.CAPTURE_HELO]   = 5000,
            -- (int)
            [AITaskTypes.RESUPPLY_CARGO] = 40000,
            -- (int) ~70 hours
            [AITaskTypes.AWACS]          = 60000,
        },

        -- (table<int,table>)
        ranks = {
            -- (table)
            [1]  = { name = "R-1 Airman Basic",      xp_required = 0 },
            -- (table)
            [2]  = { name = "R-2 Airman",            xp_required = 1000 },
            -- (table)
            [3]  = { name = "R-3 Airman First Class",xp_required = 2500 },
            -- (table)
            [4]  = { name = "R-4 Senior Airman",     xp_required = 5000 },
            -- (table)
            [5]  = { name = "R-5 Staff Sergeant",    xp_required = 8000 },
            -- (table)
            [6]  = { name = "R-6 Technical Sergeant",xp_required = 12000 },
            -- (table)
            [7]  = { name = "R-7 Master Sergeant",   xp_required = 16000 },
            -- (table)
            [8]  = { name = "R-8 Senior Master Sergeant", xp_required = 20000 },
            -- (table)
            [9]  = { name = "R-9 Chief Master Sergeant",  xp_required = 25000 },

            -- (table)
            [10] = { name = "R-10 Second Lieutenant", xp_required = 32000 },
            -- (table)
            [11] = { name = "R-11 First Lieutenant",  xp_required = 40000 },
            -- (table)
            [12] = { name = "R-12 Captain",           xp_required = 48000 },
            -- (table)
            [13] = { name = "R-13 Major",             xp_required = 58000 },
            -- (table)
            [14] = { name = "R-14 Lieutenant Colonel",xp_required = 68000 },
            -- (table)
            [15] = { name = "R-15 Colonel",           xp_required = 78000 },
            -- (table)
            [16] = { name = "R-16 Brigadier General", xp_required = 85000 },
            -- (table)
            [17] = { name = "R-17 Major General",     xp_required = 90000 },
            -- (table)
            [18] = { name = "R-18 Lieutenant General",xp_required = 95000 },
            -- (table)
            [19] = { name = "R-19 General",           xp_required = 98000 },
            -- (table)
            [20] = { name = "R-20 Commander",         xp_required = 100000 },
        },
        -- (table<string,number>) XP multiplier applied for the following airframes. Default is 1.0
        airframe_multiplier = {
            ["SA342L"] = 2.0,
            ["SA342M"] = 1.8,
            ["SA342Minigun"] = 2.2,
            ["FA-18C_hornet"] = 0.8,
            ["UH-1H"] = 1.2
        }

    },
    -- (table)
    theatre = {

        -- (table<enum,int>) REQUIRES MISSION RESTART. Weights for random generation (Airbases are excluded) 50%
        -- of zones will be strongpoints 20% logistics
        zone_type_weights = {
            -- (int)
            [ZoneTypes.STRONGPOINT] = 50,
            -- (int)
            [ZoneTypes.LOGISTICS]   = 20,
            -- (int)
            [ZoneTypes.FARP]        = 5,
            -- (int)
            [ZoneTypes.SAMSITE]     = 15,
            -- (int)
            [ZoneTypes.COMMS]       = 10,
            -- (int)
            [ZoneTypes.EWSITE]      = 5,
        },
        -- (int) REQUIRES MISSION RESTART. seed determines scenario selection, zone types and levels. Use -1 for random seed
        seed = 1972,
        -- (table)  REQUIRES MISSION RESTART
        sam_classification_thresholds = {
            -- (int) (%) rolls below this : SHORT RANGE SAM
            short_range  = 15,
            -- (int) (%) rolls below this (and above short_range) : MEDIUM RANGE SAM above
            -- medium_range threshold : LONG_RANGE SAM
            medium_range = 60,
        },

    },
    -- (table) *checks if rnough antennas are alive, not the zones themselves
    tasking_requirements = {
        -- (int)
        comms_zones_required_for_jtac = 0,
        -- (int)
        comms_zones_required_for_cas = 2,
        -- (int)
        comms_zones_required_for_sead = 2,
        -- (int)
        comms_zones_required_for_strike = 2,
        -- (int)
        comms_zones_required_for_cap = 1,
        -- (int)
        comms_zones_required_for_awacs = 2,
        -- (int)
        comms_zones_required_for_tanker = 2,
        -- (int)
        comms_zones_required_for_recon = 1,
    },

    -- (table)
    tasking = {
        -- (bool) enables/disables AI tasking system, does not affect resupply and
        -- capture mechanics
        enable = true,

        -- (int) (seconds), avoid multiples of 15 to reduce lag spikes
        BLUFOR_dispatcher_interval = 10*60+8,
        -- (int) (seconds), avoid multiples of 15 to reduce lag spikes
        REDFOR_dispatcher_interval = 8*60+8,
        -- (int) (seconds) delay between an AI flight being planned and its
        -- launch, giving players time to start up (e.g. for escort operations).
        -- Avoid multiples of 15 to reduce lag spikes
        flight_planning_lead_time = 10*60+3,

        -- (table) Scale a coalition dispatcher freq by how many real
        -- players are on the ENEMY coalition so a heavily-played side faces more AI.
        scale_by_player_count = {
            -- (bool) enable/disable the player-count scaling
            enable = true,
            -- (number) The interval is multiplied by 1/(1 + per_player*enemies).
            speedup_per_enemy_player = 0.06,
            -- (number) lower bound on the multiplier so the interval can never
            -- drop below this fraction of the configured base (0.4 = at most 2.5x
            -- faster). Prevents runaway tasking with very full servers.
            min_interval_multiplier = 0.4,
        },

        -- (int) maximum number of concurrent tasks per airbase
        max_tasks_per_airbase = 4,
        -- (int) minimum aircraft to leave in stock so AI does not empty the warehouse
        warehouse_aircraft_reserve = 1,

        -- (bool) Despawn AI fixed-wing task flights shortly after they RTB and
        -- land, freeing parking so new tasks can spawn. Prevents ramp traffic
        -- jams and helos landing on occupied spots. Helos / cargo are handled
        -- separately and are not affected.
        despawn_landed_ai_flights = true,
        -- (int) (seconds) delay after a flight is detected stationary on the
        -- ground before it is despawned. Lower = frees parking faster.
        ai_landed_despawn_delay = 20,
        -- (int) (seconds) despawn a flight that has sat on the ramp without ever
        -- getting airborne (e.g. failed to taxi / blocked at spawn). Mirrors
        -- Pretense's blocked-despawn timeout.
        ai_stuck_despawn_delay = 10*60,

        -- (table<enum,int>)
        airbase_limits = {
            -- (int)
            [AITaskTypes.JTAC]     = 2,
            -- (int)
            [AITaskTypes.CAS]      = 1,
            -- (int)
            [AITaskTypes.SEAD]     = 2,
            -- (int)
            [AITaskTypes.STRIKE]   = 2,
            -- (int)
            [AITaskTypes.CAP]      = 2,
            -- (int)
            [AITaskTypes.AWACS]    = 1,
            -- (int)
            [AITaskTypes.TANKER]   = 1,
            -- (int)
            [AITaskTypes.RECON]    = 1,
        },

                -- (table<enum,int>)
        theatre_limits = {
            -- (int)
            [AITaskTypes.JTAC]     = 4,
            -- (int)
            [AITaskTypes.CAS]      = 4,
            -- (int)
            [AITaskTypes.SEAD]     = 4,
            -- (int)
            [AITaskTypes.STRIKE]   = 4,
            -- (int)
            [AITaskTypes.CAP]      = 6,
            -- (int)
            [AITaskTypes.AWACS]    = 2,
            -- (int)
            [AITaskTypes.TANKER]   = 2,
            -- (int)
            [AITaskTypes.RECON]    = 4,
            -- (int)
            [AITaskTypes.ATTACK_CONVOY]    = 3,
            -- (int)
            [AITaskTypes.CAPTURE_CONVOY]    = 3,
            -- (int)
            [AITaskTypes.RESUPPLY_CARGO]    = 2,
        },

        -- (bool) AI dispatches STRIKE missions on its own. May cause issues as most structures are neutral.
        enable_auto_strike = false,

        -- (int)
        max_capture_helicopters_per_logistics_zone = 4,
        -- (int)
        max_attack_convoys_per_strongpoint_zone = 2,

        -- (int) (meters)
        range_for_recon_to_discover_zone = 15*1000,
        -- (int) (meters) a candidate enemy zone is only attackable if it lies within this distance of the current frontline.
        max_distance_to_frontline_for_offensive = 150*1000,
        -- (int) (meters) from the nearest enemy zone
        min_cleareance_dist_for_awacs = 70*1000
    },

    -- (table)
    hunt = {
        -- (bool) enables/disables the "hunt experienced players" feature. When
        -- enabled, CAP flights of the sides below are tasked to eliminate enemy
        -- players that have accumulated a high amount of unclaimed XP.
        enable_hunt_experienced_players = true,

        -- (table) which coalitions send CAP to hunt enemy players. If missing,
        -- only RED hunts.
        sides = {
            red = true,
            blue = true,
        },

        -- (int) minimum unclaimed XP a player must hold before becoming a hunt
        -- target. Unclaimed XP is the in-mission XP not yet cashed in by landing.
        unclaimed_xp_for_hunt = 4000,

        -- (int) (seconds) how often the hunt evaluator runs. Avoid multiples of
        -- 15 to reduce lag spikes.
        hunt_dispatcher_interval = 5*60+7,

        -- (int) maximum number of concurrent hunt CAP flights per side
        max_hunt_flights = 2,

        -- (int) (meters) only hunt players within this range of the hunting
        -- side's home base, prevents tasking flights across the whole map
        max_hunt_range = 250*1000,

        -- (bool) if no existing CAP flight is available to be redirected onto
        -- the target, spawn a dedicated CAP flight outside the AI dispatcher
        spawn_if_no_cap = true,
    },

    -- (table) periodic large-scale offensives.
    major_offensive = {
        -- (bool) enable/disable the major offensive for BLUE
        enable_blue = true,
        -- (bool) enable/disable the major offensive for RED
        enable_red = true,

        -- (int) (seconds) minimum delay between offensives for a coalition
        min_interval = 2*60*60,
        -- (int) (seconds) maximum delay between offensives for a coalition. Each
        -- offensive picks a random time between min and max.
        max_interval = 3*60*60,

        -- (int) (seconds) stagger between each flight launch in a package so they
        -- do not all spawn on the same instant (reduces lag spikes / parking
        -- contention). Avoid multiples of 15.
        launch_stagger = 11,

        -- (bool) only launch if the coalition still holds an airbase and at least
        -- one COMMS tower
        require_comms_and_airbase = true,

        -- (table)
        package = {
            -- (int) escort/sweep fighters
            cap = 1,
            -- (int) close air support
            cas = 2,
            -- (int) SEAD against enemy SAM sites
            sead = 1,
            -- (int) strike against enemy logistics/comms/airbase statics
            strike = 1,
            -- (int) AWACS support flights
            awacs = 0,
        },


        -- (bool) distribute the package across all friendly airbases that have
        -- stocks
        distribute_across_airbases = true,
    },

    -- (table)
    tanker = {
        -- (int) (seconds)
        spawn_delay_min = 12,
        -- (int) (seconds)
        spawn_delay_max = 12,
        -- (int) (meters) nearest enemy zone to source airbase
        minimum_enemy_distance = 10*1000,
        -- (number) place tanker sector at this ratio from source toward nearest enemy
        -- zone
        midpoint_ratio = 0.5,
        -- (int) (meters) switch leg when this close to endpoint
        route_switch_distance = 3000,
        -- (int) (meters) straight refuel leg length
        leg_length = 100*1000,
        -- (int) (meters) width of drawn sector corridor
        sector_width = 40*1000,
        -- (int) (meters)
        rounded_corner_radius = 5000,
        -- (int) number of segments per corner arc
        rounded_corner_segments = 5,
        -- (int)
        edge_inset = 10*1000,


        -- (string)
        text_title = "Tanker Sector",
        -- (table<number>)
        text_color = {56/255,56/255,56/255,1},
        -- (table<number>)
        text_background = {156/255,156/255,156/255,0.6},
        -- (table<number>)
        line_color = {156/255,156/255,156/255,1},

        -- (table)
        drogue = {
            -- (int) feet
            altitude_ft = 23000,
            -- (int) m/s
            speed = 232,
        },
        -- (table)
        boom = {
            -- (int)
            altitude_ft = 20000,
            -- (int) m/s
            speed = 220,
        },
        -- (table)
        frequencies = {
            -- (int)
            min_MHz = 296,
            -- (int)
            max_MHz = 302
        },
        -- (table)
        tacan = {
            -- (int)
            min_ch = 50,
            -- (int)
            max_ch = 80
        } -- __X, the Y channel cannot be set via script (DCS Core issue)
    },

    -- (table)
    awacs = {
        -- (int) feet, on-station orbit altitude
        altitude_ft = 24000,
        -- (int) knots, on-station orbit speed
        speed_kts = 450,
        -- (int) (meters) racetrack half-length (distance from center to each orbit point)
        leg_half_length = 5000,
        -- (int) (meters) how close to the orbit the AWACS must get before it is
        -- considered on station and the frequency text box is drawn
        on_station_radius = 4000,

        -- (string) ex in this case: AWACS 281 AM
        text_title = "AWACS",
        -- (table<number>)
        text_color = {1,1,1,1},
        -- (table<number>)
        text_background = {189/255,154/255,15/255,0.6},

        -- (table<coalition.side,table>) AM frequency band assigned per side
        frequencies = {
            [coalition.side.RED]  = { min_MHz = 271, max_MHz = 276 }, -- Red AWACS/GCI
            [coalition.side.BLUE] = { min_MHz = 277, max_MHz = 282 }, -- Blue AWACS/GCI
        },
    },

    -- (table)
    ctld = {
        -- (string)
        unpacked_asset_prefix = "unpacked_",
        -- (string)
        packed_asset_prefix = "packed_",
        -- (int) Global limit for all placed assets
        max_placed_assets = 500,
        -- (table) containers carrying supplies, usable as a storage by both sides once on the ground
        supply_containers = {
            -- (bool) spawned as neutral objects, if disabled they belong to the side that last put them down
            neutral = true,
            -- (int) maximum containers in the mission, shared by both sides
            max_containers = 100,
            -- (int) (meters) CTLD can use the supplies of the containers within this distance
            range = 300,
            -- (table) REQUIRES MISSION RESTART. container sizes, in menu order
            sizes = {
                {
                    -- (string) unique, letters only
                    id = "small",
                    -- (string)
                    desc = "Small Supply Container",
                    -- (string) DCS cargo type
                    static_type = "cds_crate",
                    -- (int) supplies carried, this is also the price
                    supplies = 75,
                    -- (int) parts it counts for in the aircraft max parts limit
                    cargo_slots = 1,
                    -- (int) (kg)
                    weight = 400,
                },
                {
                    -- (string) unique, letters only
                    id = "medium",
                    -- (string)
                    desc = "Medium Supply Container",
                    -- (string) DCS cargo type
                    static_type = "iso_container_small",
                    -- (int) supplies carried, this is also the price
                    supplies = 200,
                    -- (int) parts it counts for in the aircraft max parts limit
                    cargo_slots = 2,
                    -- (int) (kg)
                    weight = 1500,
                },
                {
                    -- (string) unique, letters only
                    id = "large",
                    -- (string)
                    desc = "Large Supply Container",
                    -- (string) DCS cargo type
                    static_type = "iso_container",
                    -- (int) supplies carried, this is also the price
                    supplies = 500,
                    -- (int) parts it counts for in the aircraft max parts limit
                    cargo_slots = 4,
                    -- (int) (kg)
                    weight = 4000,
                },
            },
        },
        -- (string)
        cargo_crate_template = "container_cargo",
        -- (int) (meters)
        search_radius = 100,
        -- (int) (meters)
        random_crate_spacing = 6,

        -- (table) constructed FARP requirements (CTLD-built FARPs, not zone FARPs)
        farp_construction = {
            -- (int) supplies taken from the nearby supply containers to build a FARP
            required_supplies = 300,
            -- (int) (meters) minimum distance a constructed FARP must be from ANY zone
            min_zone_distance = 5000,
            -- (int) (meters) distance ahead of the constructing aircraft's nose where the FARP is centered,
            -- must clear the whole FARP layout (pads + Config.farp_assets) so nothing spawns on the aircraft
            spawn_distance = 150,
        },
        -- (bool)
        allow_unpacking_in_zones = true,
        -- (bool) WARN this is needed for operations and ctld units to work
        allow_unloading_in_zones = true,
        -- (bool)
        enable_weighted_loading = false,

        -- (table<string>)
        FARP_names = {
            "Elara",
            "Io",
            "Ariel",
            "Europa",
            "Mars",
            "Jupiter",
            "Phobos",
            "Deimos",
            "Callisto",
            "Iocaste"
        }
    },

    -- (table) MOAB (GBU-43) airdrop: scripted blast with a rolling shockwave. Hits everything, friendlies included
    moab = {
        -- (bool) enables the scripted MOAB blast when a matching weapon is released
        enabled = true,
        -- (table<string>) weapon type names (case-insensitive, partial match) that trigger the blast
        weapon_types = {"GBU_43"},
        -- (int) (meters) the closest airborne player within this distance of the release point is credited as the dropper
        dropper_search_radius = 3000,
        -- (table) shockwave arrival curve as {distance (m), time (s)} pairs, linearly interpolated
        shockwave_curve = {{0,0},{500,1},{1000,2.5},{2000,5},{2500,6.5}},
        -- (int) (meters) everything inside this radius is destroyed (fireball)
        fireball_radius = 250,
        -- (table) (meters) destruction radius per target class
        kill_radius = {
            -- (int) (meters)
            tank = 300,
            -- (int) (meters)
            ifv_apc = 400,
            -- (int) (meters) trucks, SAMs, AAA and any other ground vehicle
            truck_sam_aaa = 600,
            -- (int) (meters)
            infantry = 700,
            -- (int) (meters)
            ship = 300,
            -- (int) (meters) statics: ammo depots, comms towers, crates...
            static = 500,
            -- (int) (meters) aircraft on the ground
            parked_aircraft = 900,
            -- (int) (meters) aircraft in the air (3D distance)
            air = 1000,
            -- (int) (meters) map buildings
            scenery = 400,
        },
        -- (int) (meters) targets outside their kill radius still get light damage out to this radius
        light_damage_radius = 2500,
        -- (int) explosion power used on a target inside its kill radius (survivors are removed after 0.5s)
        kill_power = 150,
        -- (int) explosion power just outside a target's kill radius, falling off with distance
        damage_power_max = 40,
        -- (int) explosion power at the edge of light_damage_radius
        damage_power_min = 2,
        -- (bool) flatten map buildings inside kill_radius.scenery
        destroy_scenery = true,
        -- (bool) fireball at ground zero
        effect_fireball = true,
        -- (bool) fireball rising off the ground during the first seconds
        effect_column = true,
        -- (bool) large dust and smoke cloud at ground zero, made of several merged plumes
        effect_cloud = true,
        -- (int) number of plumes around the central one
        cloud_plumes = 4,
        -- (int) (meters) radius of the plume cluster, small enough for the plumes to merge into one cloud
        cloud_radius = 60,
        -- (table) cloud decay stages as {smoke preset, density, duration (s)}. Presets 5 to 8 are small to huge smoke
        cloud_stages = {{8, 1, 90}, {7, 0.9, 150}, {6, 0.6, 240}},
        -- (bool) a few small scattered grass fires near ground zero
        effect_fires = true,
        -- (int) number of grass fires
        fire_count = 4,
        -- (int) (meters) fires are scattered within this distance of ground zero
        fire_radius = 150,
        -- (int) (seconds) maximum fire duration (each fire lasts 50 to 100% of it)
        fire_duration = 240,
        -- (int) (meters) players within this distance get a blast warning
        alert_radius = 5000,
    },

    -- (table) Infantry squads
    squads = {
        -- (bool) master for the infantry squad system
        enabled = true,
        -- (int) (seconds) how often squad behaviours (mortar fire, effect expiry)
        -- are evaluated
        behaviour_tick = 30,

        mortar = {
            req_supplies = 125,
            troop_slots = 5,
            soldiers = 5,
            -- (int) (meters) max range a mortar team will engage enemy units within
            range = 6000,
            -- (int) (seconds) interval between mortar shots
            fire_interval = 30,
            -- (int) total rounds the team can fire before going dry
            ammo = 20,
        },
        engineer = {
            req_supplies = 125,
            troop_slots = 3,
            soldiers = 4,
            -- (number) supply production multiplier applied to the host zone while
            -- the engineers are active (e.g. 1.5 = +50% production)
            production_ration = 2.0,
            -- (int) (seconds) how long the production boost lasts
            duration = 60*60,
        },
        sabotage = {
            req_supplies = 80,
            troop_slots = 4,
            soldiers = 6,
            -- (int) (meters) max distance from the target enemy zone the squad may
            -- deploy at
            range = 2000,
            -- (number) supply production multiplier applied to the sabotaged enemy
            -- zone
            production_ration = 0.10,
            -- (int) (seconds) how long the production reduction lasts
            duration = 60*60,
            -- (bool) allow the squad to destroy the target zone's COMMS tower
            can_destroy_comms = true,
        },
    },

    -- (int) (meters)
    capture_helicopter_max_range = 150*1000 ,

    -- (table<string>) player helicopters allowed to capture a neutral zone by landing in it
    allowed_helicopters_capture = {
        "UH-1H",
        "Mi-8MT",
        "Mi-24P",
        "CH-47Fbl1",
        "SA342L",
        "SA342M",
        "SA342Mistral",
        "SA342Minigun",
        "UH-60L",
    },

    -- "Capture Area" logistics command: player airplanes stopped in a neutral zone capture it
    -- by holding position
    airplane_capture = {
        -- (table<string>) airframes given the command
        aircraft_types = {
            "C-130J-30",
            "AV8BNA",
            "AJS37",
        },
        -- (int) (seconds) time the aircraft must hold position once stopped
        hold_time = 60,
        -- (number) (m/s) ground speed under which the aircraft is considered stopped
        max_stopped_speed = 1,
    },

    -- (int) (meters) the range at which enemy zones will be discovered from
    -- friendly zones
    max_ground_recon_range = 30000,

    -- (int) (seconds) time without movement after which a convoy is considered
    -- stuck and will be removed
    stuck_convoy_timeout = 8*60,
    -- (int) (seconds) for attack convoys only, keep above 10 minutes
    attack_convoy_stuck_timeout = 15*60,
    -- (int) (meters)
    attack_convoy_range = 60000,
    -- (int) (meters) stand-off distance an attack convoy stops at from each target before firing
    attack_convoy_standoff = 50,
    -- (int) max number of targets an attack convoy will move up to and engage in sequence
    attack_convoy_max_targets = 15,
    -- (int) (meters) max distance a strongpoint will send a capture convoy to a neutral zone
    capture_convoy_range = 100000,
    -- (int) The amount of convoys given to every STRONGPOINT when starting the mission
    base_convoy_count = 2,

    --- (string) Skill of AI: "Average", "Good", "High", "Excellent"
    ground_units_skill = "High",

    -- (int)
    jtac_smoke_stock = 8,

    -- (table)
    naval_ground_strike = {
        -- (int) (seconds)
        naval_strike_launch_interval = 10,
        -- (int)
        naval_strike_salvo_size = 10,
    },

    -- (int) - (meters) minimum distance from zone center for spawned units and
    -- statics
    unit_spawn_inner_radius = 200,

    -- (table<enum,table>) supply storage statics, per storage type
    supply_storage = {
        -- (table) LOGISTICS / AIRBASE / FARP / ROADBASE zones
        [SupplyStorageTypes.AMMO_DEPOT] = {
            -- (table<enum,table>) REQUIRES MISSION RESTART. The static spawned, per era
            static = {
                [Eras.WW2]          = { type = "Building08_PBR", category = "Fortification" },
                [Eras.EARLYCOLDWAR] = { type = "Building08_PBR", category = "Fortification" },
                [Eras.LATECOLDWAR]  = { type = "Building08_PBR", category = "Fortification" },
                [Eras.MODERN]       = { type = ".Ammunition depot", category = "Warehouses" },
            },
            -- (int) (seconds) time it takes to be rebuilt after being destroyed
            rebuild_time = 45*60,
            -- (int) (meters) CTLD can load and unpack supplies within this distance
            ctld_range = 5000,
            -- (table<int,int>) supplies produced per minute, per zone level
            production = {
                -- (int)
                [1] = 5,
                -- (int)
                [2] = 10,
                -- (int)
                [3] = 20,
                -- (int)
                [4] = 25,
            },
            -- (table<int,int>) maximum supplies stored, per zone level
            capacity = {
                -- (int)
                [1] = 1500,
                -- (int)
                [2] = 2500,
                -- (int)
                [3] = 3500,
                -- (int)
                [4] = 5000,
            },
        },
        -- (table) all other zones
        [SupplyStorageTypes.MEDIUM_STORAGE] = {
            -- (table<enum,table>) REQUIRES MISSION RESTART. The static spawned, per era
            static = {
                [Eras.WW2]          = { type = "Sandbag_15", category = "Fortification" },
                [Eras.EARLYCOLDWAR] = { type = "Sandbag_15", category = "Fortification" },
                [Eras.LATECOLDWAR]  = { type = "Sandbag_15", category = "Fortification" },
                [Eras.MODERN]       = { type = "Sandbag_15", category = "Fortification" },
            },
            -- (int) (seconds) time it takes to be rebuilt after being destroyed
            rebuild_time = 20*60,
            -- (int) (meters) CTLD can load and unpack supplies within this distance
            ctld_range = 300,
            -- (table<int,int>) supplies produced per minute, per zone level
            production = {
                -- (int)
                [1] = 2,
                -- (int)
                [2] = 2,
                -- (int)
                [3] = 2,
                -- (int)
                [4] = 2,
            },
            -- (table<int,int>) maximum supplies stored, per zone level
            capacity = {
                -- (int)
                [1] = 500,
                -- (int)
                [2] = 500,
                -- (int)
                [3] = 500,
                -- (int)
                [4] = 500,
            },
        },
    },

    -- (table)
    farp_assets = {
        -- (table) offsets for the FARP statics and vehicles, relative to the FARP zone center
        statics = {
            -- Pad (centre point)
            { type = "FARP", category = "Heliports", shape_name = "FARPS", offset_x = 0, offset_y = 0 },

            -- Fuel depots (inner column, north end - closest to the pads for refuelling)
            { type = "FARP Fuel Depot", category = "Fortifications", offset_x = 38, offset_y = -45 },
            { type = "FARP Fuel Depot", category = "Fortifications", offset_x = 15, offset_y = -45 },

            -- Tents (outer column, north end)
            { type = "FARP Tent", category = "Fortifications", offset_x = 20, offset_y = -76 },
            { type = "FARP Tent", category = "Fortifications", offset_x = 0, offset_y = -76 },

            -- Ammo storage (outer column, south end - away from the fuel)
            { type = "FARP Ammo Dump Coating", category = "Fortifications", offset_x = -25, offset_y = -76 },
            { type = "FARP Ammo Dump Coating", category = "Fortifications", offset_x = -50, offset_y = -76 },
        },
        -- (table) offsets for the FARP vehicles, relative to the FARP zone center
        vehicles = { offset_x = -30, offset_y = -45 },
    },

    -- (table) Roadbase (highway strip) zones. Per-zone runway geometry
    -- (heading, length, offsets) lives in scenarios.lua.
    roadbase = {
        -- (int) (meters) default runway width when a zone does not set runway_width
        default_runway_width = 30,
        -- (number) multiplier applied to farp_assets.statics offsets so the
        -- roadbase statics are spread further from the road, prevents FARP pending
        -- state
        statics_offset_multiplier = 1.6,

        -- (table) "Illuminate Nearest Roadbase" radio command
        illumination = {
            -- (int) (meters) max distance from the requesting aircraft to the roadbase
            max_request_range = 20*1000,
            -- (int) (seconds) cooldown per roadbase between two requests
            cooldown = 2*60,
            -- (int) (meters) approximate spacing between flares along the runway
            flare_spacing = 450,
            -- (int) minimum number of flares, whatever the runway length
            min_flares = 3,
            -- (int) (meters) flare release height above ground
            flare_height_agl = 180,
            -- (int) illumination bomb power
            flare_power = 50000,
        },

        -- (table) portable TACAN spawned at each roadbase
        tacan = {
            -- (int) first channel (X band) assigned to roadbases
            base_channel = 90,
            -- (int) number of channels in the pool (base_channel .. base_channel+count-1).
            -- Default 90X..119X avoids tankers (50X..80X) and carriers (71X/74X)
            channel_count = 30,
            -- (string) callsign used when the zone name is too short to derive one
            fallback_callsign = "RDB",
            -- (int) (meters) beacon offset from the zone center
            offset_x = 45,
            offset_y = -65,
        },

        -- (table) vehicles parked at the 4 runway corners: block the road and
        -- mark the thresholds with their headlights at night
        roadblocks = {
            -- (string) vehicle type
            vehicle_type = "Tigr_233036",
            -- (int) (meters) how far inside the runway edge the vehicles park
            edge_inset = 6,
            -- (int) (meters) vehicles face a point this far down the runway from their threshold
            aim_distance = 50,
        },

        -- (table) windsock static spawned at the zone center
        windsock = { type = "Windsock", shape_name = "H-Windsock_RW", category = "Fortifications" },
    },

    -- (int) (seconds)
    comms_tower_respawn_time = 55*60,

    -- (table) Warehouse supply distribution percentages by airbase tier, make sure
    -- they add up to 1.0 exactly, this runs rarely.
    warehouse_supply_distribution = {
        -- (number) % of supplies to tier 1 airbases
        tier_1 = 0.15,
        -- (number) % of supplies to tier 2 airbases
        tier_2 = 0.20,
        -- (number) % of supplies to tier 3 airbases
        tier_3 = 0.25,
        -- (number) % of supplies to tier 4 airbases
        tier_4 = 0.40,
    },

    -- (table) Minimum AI payload stock per airbase. Executed after mission generation
    -- and AI resupplies
    ai_payload_floor = {
        -- (bool) on/off switch for the payload floor
        enable = true,
        -- (int) sorties per task type guaranteed at each red airbase, by tier
        red = {
            tier_1 = 1,
            tier_2 = 2,
            tier_3 = 2,
            tier_4 = 3,
        },
        -- (int) sorties per task type guaranteed at each blue airbase, by tier
        blue = {
            tier_1 = 0,
            tier_2 = 0,
            tier_3 = 0,
            tier_4 = 0,
        },
    },

    -- (table)
    EWRS = {
        -- (bool) enables/disables the EWRS system
        enable = true,
        -- (int) (seconds)
        standard_refresh_time = 20,
        -- (int) maximum number of aircraft displayed per message
        max_aircraft_per_text = 6,
    },

    -- -- (ignore)
    -- ATIS_enabled = false,
    -- -- (ignore)
    -- ATIS_frequencies = {
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Vaziani] = 127.5*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Batumi] = 118.250*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Kutaisi] = 118.600*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Senaki_Kolkhi] = 119.100*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Kobuleti] = 119.450*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Sukhumi_Babushara] = 120.250*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Caucasus.Gudauta] = 120.750*1e6,

    --     -- (int) (Hertz)
    --     [Airbases.Syria.An_Nasiriyah] = 118.600*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Syria.Shayrat] = 127.5*1e6,
    --     -- (int) (Hertz)
    --     [Airbases.Syria.Rayak] = 119.450*1e6,
    -- },




    -- (table)
    carrier_setup = {
        -- (string)
        carrier_unit_name = "CVN-74 John C. Stennis",
        -- (string) only for warehouse attribution
        supercarrier_unit_name = "CVN-71 Theodore Roosevelt",
        -- (string) set to nil if no Tomahawk launcher in the mission
        tomahawk_launcher_unit_name = "Naval Launcher",
        -- (bool)
        enabled = true,
    },

    -- (table)
    lha_setup = {
        -- (string)
        lha_unit_name = "LHA Tarawa",
        -- (string) display/zone name for the LHA pseudo-zone (defaults to lha_unit_name)
        name = "LHA",
        -- (bool)
        enabled = true,
    },
    -- (table)
    motd = {
        -- (bool) enables/disables the MOTD system
        enable = false,
        -- (int) (seconds) how long the MOTD is displayed for
        display_time = 5,
        -- (int) (seconds) how often the MOTD is displayed, set to 0 to disable repeating
        period = 30,
        -- (string) Message
        message = "Crossfire MOTD, this message will repeat itself."
    },

    -- (table)
    draw_color_palette = {

        -- (table<...>)
        red_palette = {
                {0.8, 0.1, 0.1, 0.9},  -- Border: Bright, distinct red for clear boundary definition
                {0.8, 0.1, 0.1, 0.2},  -- Fill: Subtle red tint, slightly reduced opacity to preserve map detail
                {1.0, 1.0, 1.0, 1.0},  -- Text: Pure white for maximum contrast and legibility
                {0.4, 0.0, 0.0, 0.4}   -- Text background: Deep, moderately opaque red to ground the white text
            },
            -- (table<...>)
            blue_palette = {
                {0.1, 0.3, 0.9, 0.9},  -- Border: Bright, distinct blue
                {0.1, 0.3, 0.9, 0.2},  -- Fill: Subtle blue tint
                {1.0, 1.0, 1.0, 1.0},  -- Text: Pure white
                {0.0, 0.1, 0.4, 0.4}   -- Text background: Deep, moderately opaque blue
            },
            -- (table<...>)
            neutral_palette = {
                {0.5, 0.5, 0.5, 0.9},  -- Border: Solid neutral grey
                {0.5, 0.5, 0.5, 0.2},  -- Fill: Subtle grey tint
                {1.0, 1.0, 1.0, 1.0},  -- Text: Pure white
                {0.2, 0.2, 0.2, 0.6}   -- Text background: Dark grey to frame the text
            },

        -- (table<number>) dividing frontline color (RGBA): solid white
        frontline_color = {1.00, 1.00, 1.00, 0.95},
        -- (int) line style (1=solid, 2=dashed, 3=dotted, see utils.LineStyle)
        frontline_linestyle = 1,

        -- (table<number>) roadbase runway outline color (RGBA): amber/yellow
        roadbase_runway_border = {1.0, 0.85, 0.2, 0.95},
        -- (table<number>) roadbase runway fill color (RGBA): dark asphalt
        roadbase_runway_fill = {0.12, 0.12, 0.12, 0.65},

        -- (table<number>) supply storage brackets and center square color (RGBA): white
        supply_storage_color = {1.0, 1.0, 1.0, 0.95},
    },
    enable_frontline = true,
    -- (bool) shows the supply storages on the F10 map, enemy ones only once their zone is discovered
    -- the brackets around a storage show its ctld_range
    enable_supply_storage_marks = true,
    -- (int) (meters) width of the square drawn on the supply storage
    supply_storage_mark_size = 40,

}

-- (ignore)
-- Stats tracking table should not be edited unless comprehensively understood
stats = {
    neutral_zones = 0,
    red_zones = 0,
    blue_zones = 0,

    blue_sam_sites = 0,
    blue_logistics_zone = 0,
    blue_farp_zones = 0,
    blue_roadbases = 0,
    blue_comms_zones = 0,
    blue_airbases = 0,
    blue_ew_zones = 0,
    blue_strongpoints = 0,
    blue_total_comms_zones = 0,

    blue_ammo_depots = 0,
    blue_comms_antennas = 0,
    blue_discovered_zones = {},
    blue_enroute_resupply = {},
    red_sam_sites = 0,
    red_farp_zones = 0,
    red_roadbases = 0,
    red_logistics_zone = 0,
    red_comms_zones = 0,
    red_airbases = 0,
    red_ew_zones = 0,
    red_strongpoints = 0,
    red_total_comms_zones = 0,

    red_ammo_depots = 0,
    red_comms_antennas = 0,
    red_discovered_zones = {},
    red_enroute_resupply = {},
}


-- This table allows you to link the in-mission groups to the script logic
-- Group names from the mission editor.
GroupData = {
    COMMON_ASSETS = {
        BLUE = {
            resupply_aircraft = {
                EARLYCOLDWAR = "C130 Early",
                LATECOLDWAR  = "C130 Early",
                MODERN       = "C130",
            },
            capture_helicopter = {
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR Reinforcement Helicopter",
                LATECOLDWAR  = "BLUE EARLYCOLDWAR Reinforcement Helicopter",
                MODERN       = "BLUE Capture Helo",
            },
            reinforcement_helicopter = {
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR Reinforcement Helicopter",
                LATECOLDWAR  = "BLUE LCW Reinforcement Helo",
                MODERN       = "BLUE Reinforcement Helo",
            },
            LHA_capture_helicopter = {
                LATECOLDWAR  = "LHA Capture Helicopter",
                MODERN       = "LHA Capture Helicopter",
            },
            attack_convoy = {
                WW2          = "BLUE WW2 Attack Convoy",
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR Attack Convoy",
                LATECOLDWAR  = "BLUE LATECOLDWAR Attack Convoy",
                MODERN       = "BLUE MODERN Attack Convoy",
            },
            capture_convoy = {
                WW2          = "BLUE WW2 Convoy",
            },
            jtac = {
                LATECOLDWAR  = "BLUE LATECOLDWAR JTAC",
                MODERN       = "BLUE JTAC",
            },
            farp = {
                EARLYCOLDWAR = "BLUE FARP VEHICLES",
                LATECOLDWAR  = "BLUE FARP VEHICLES",
                MODERN       = "BLUE FARP VEHICLES",
            },
            tanker_drogue = {
                EARLYCOLDWAR = "BLUE DROGUE TANKER",
                LATECOLDWAR  = "BLUE DROGUE TANKER",
                MODERN       = "BLUE DROGUE TANKER",
            },
            tanker_boom = {
                EARLYCOLDWAR = "BLUE BOOM TANKER",
                LATECOLDWAR  = "BLUE BOOM TANKER",
                MODERN       = "BLUE BOOM TANKER",
            },

            cas = {
                WW2          = "BLUE WW2 CAS",
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR CAS",
                LATECOLDWAR  = "BLUE LATECOLDWAR CAS",
                MODERN       = "BLUE CAS",
            },
            sead = {
                LATECOLDWAR  = "BLUE LATECOLDWAR SEAD",
                MODERN       = "BLUE SEAD",
            },
            strike = {
                WW2          = "BLUE WW2 STRIKE",
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR STRIKE",
                LATECOLDWAR  = "BLUE LATECOLDWAR STRIKE",
                MODERN       = "BLUE STRIKE",
            },
            cap = {
                WW2          = "BLUE WW2 CAP",
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR CAP",
                LATECOLDWAR  = "BLUE LATECOLDWAR CAP",
                MODERN       = "BLUE CAP",
            },
            awacs = {
                LATECOLDWAR  = "BLUE LATECOLDWAR AWACS",
                MODERN       = "BLUE AWACS",
            },
            recon = {
                WW2          = "BLUE WW2 RECON",
                EARLYCOLDWAR = "BLUE EARLYCOLDWAR RECON",
                LATECOLDWAR  = "BLUE LATECOLDWAR RECON",
                MODERN       = "BLUE RECON",
            },
        },

        RED = {
            resupply_aircraft = {
                EARLYCOLDWAR = "AN26B",
                LATECOLDWAR  = "IL76",
                MODERN       = "IL76",
            },
            capture_helicopter = {
                EARLYCOLDWAR = "RED Capture Helo",
                LATECOLDWAR  = "RED Capture Helo",
                MODERN       = "RED Capture Helo",
            },
            reinforcement_helicopter = {
                EARLYCOLDWAR = "RED Reinforcement Helo",
                LATECOLDWAR  = "RED Reinforcement Helo",
                MODERN       = "RED Reinforcement Helo",
            },
            attack_convoy = {
                WW2          = "RED WW2 Attack Convoy",
                EARLYCOLDWAR = "RED EARLYCOLDWAR Attack Convoy",
                LATECOLDWAR  = "RED LATECOLDWAR Attack Convoy",
                MODERN       = "RED MODERN Attack Convoy",
            },
            capture_convoy = {
                WW2          = "RED WW2 Convoy",
            },
            jtac = {
                LATECOLDWAR  = "RED JTAC",
                MODERN       = "RED JTAC",
            },
            farp = {
                EARLYCOLDWAR = "RED FARP VEHICLES",
                LATECOLDWAR  = "RED FARP VEHICLES",
                MODERN       = "RED FARP VEHICLES",
            },
            tanker_drogue = {
                EARLYCOLDWAR = "RED DROGUE TANKER",
                LATECOLDWAR  = "RED DROGUE TANKER",
                MODERN       = "RED DROGUE TANKER",
            },
            tanker_boom = {
                EARLYCOLDWAR = "RED BOOM TANKER",
                LATECOLDWAR  = "RED BOOM TANKER",
                MODERN       = "RED BOOM TANKER",
            },
            cas = {
                WW2          = "RED WW2 CAS",
                EARLYCOLDWAR = "RED EARLYCOLDWAR CAS",
                LATECOLDWAR  = "RED LATECOLDWAR CAS",
                MODERN       = "RED CAS",
            },
            sead = {
                LATECOLDWAR  = "RED LATECOLDWAR SEAD",
                MODERN       = "RED SEAD",
            },
            strike = {
                WW2          = "RED WW2 STRIKE",
                EARLYCOLDWAR = "RED EARLYCOLDWAR STRIKE",
                LATECOLDWAR  = "RED LATECOLDWAR STRIKE",
                MODERN       = "RED STRIKE",
            },
            cap = {
                WW2          = "RED WW2 CAP",
                EARLYCOLDWAR = "RED EARLYCOLDWAR CAP",
                LATECOLDWAR  = "RED LATECOLDWAR CAP",
                MODERN       = "RED CAP",
            },
            awacs = {
                LATECOLDWAR  = "RED AWACS",
                MODERN       = "RED AWACS",
            },
            recon = {
                WW2          = "RED WW2 RECON",
                EARLYCOLDWAR = "RED EARLYCOLDWAR RECON",
                LATECOLDWAR  = "RED LATECOLDWAR RECON",
                MODERN       = "RED RECON",
            },
        }
    },
}
