# Configuration reference

<!-- Generated from src/setup/common/schema.js. Do not edit; run: node src/setup/common/generateConfigDocs.js -->

Every key of `variables.json`. **Default** is what applies when the key is left out; **required** keys must be there.
**Example** is the value in `variables.example.json`. A change reaches an installed server only through setup or by editing its `variables.txt`.

## Top level

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `INSTANCE_NAME` | string | required | `"server"` | `INSTANCE_NAME` | Name of this server: folders, systemd unit and screen session. |
| `TARGET_DIR_NAME` | string | required | `"minecraft-server"` |  | Folder under your home directory that holds every instance. |

## BACKUPS

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `BACKUPS_PATH` | string | required | `"none"` | `BACKUPS_PATH` | Where backups go: "none" (inside the install folder) or an absolute path. |
| `COMPRESSION_LEVEL` | integer, 1 to 19 | required | `3` | `COMPRESSION_LEVEL` | zstd compression level; higher is smaller and slower. |
| `MAX_STORAGE_GB` | integer, at least 1 | required | `30` | `MAX_STORAGE_GB` | Space all backups may take before the oldest are deleted. |
| `DO_GENERATION_BACKUPS` | boolean |  | `true` | `DO_GENERATION_BACKUPS` | Keep daily, weekly and monthly backups besides the hourly ones. |
| `MAX_HOURLY_BACKUPS` | integer, at least 0 | required | `24` | `MAX_HOURLY_BACKUPS` | Hourly backups to keep. |
| `MAX_DAILY_BACKUPS` | integer, at least 0 | required | `3` | `MAX_DAILY_BACKUPS` | Daily backups to keep. |
| `MAX_WEEKLY_BACKUPS` | integer, at least 0 | required | `2` | `MAX_WEEKLY_BACKUPS` | Weekly backups to keep. |
| `MAX_MONTHLY_BACKUPS` | integer, at least 0 | required | `1` | `MAX_MONTHLY_BACKUPS` | Monthly backups to keep. |
| `MAX_UPDATE_BACKUPS` | integer, at least 1 | `5` | `5` | `MAX_UPDATE_BACKUPS` | Backups taken before an update to keep. |
| `MAX_CUSTOM_BACKUPS` | integer, at least 0 | 0 |  | `MAX_CUSTOM_BACKUPS` | Count limit for general and custom archives; 0 means none. |
| `BACKUP_HOURLY_LEVEL` | integer, 1 to 19 | COMPRESSION_LEVEL |  | `BACKUP_HOURLY_LEVEL` | zstd level for hourly backups. |
| `BACKUP_ARCHIVE_LEVEL` | integer, 1 to 19 | higher of COMPRESSION_LEVEL and 15 |  | `BACKUP_ARCHIVE_LEVEL` | zstd level for daily, weekly and monthly archives. |
| `BACKUP_ZSTD_THREADS` | integer, 0 to 256 | half the cores, 1 to 4 |  | `BACKUP_ZSTD_THREADS` | Threads zstd may use; 0 means all cores. |
| `BACKUP_STAGING_MODE` | enum: `auto`, `mirror`, `reflink`, `fresh` | auto |  | `BACKUP_STAGING_MODE` | How files are staged before they are compressed. |
| `BACKUP_FOLLOW_SYMLINKS` | boolean | true |  | `BACKUP_FOLLOW_SYMLINKS` | Follow symlinks that point outside the server folder. |
| `BACKUP_EXTRA_EXCLUDES` | words | empty |  | `BACKUP_EXTRA_EXCLUDES` | Space-separated rsync patterns left out of backups. |
| `BACKUP_SPACE_MARGIN_PCT` | integer, 0 to 50 | 5 |  | `BACKUP_SPACE_MARGIN_PCT` | Free-space margin, in percent, checked before a backup. |
| `BACKUP_TIMEOUT_MINUTES` | integer, at least 1 | 120 |  | `BACKUP_TIMEOUT_MINUTES` | A backup running longer than this is stopped. |
| `BACKUP_SKIP_ALERT_AFTER` | integer, at least 1 | 3 |  | `BACKUP_SKIP_ALERT_AFTER` | Skipped backups in a row before a notification. |
| `BACKUP_ARCHIVE_MAX_ATTEMPTS` | integer, at least 1 | 3 |  | `BACKUP_ARCHIVE_MAX_ATTEMPTS` | Failed attempts per archive tier and day before giving up. |
| `BACKUP_LOG_MAX_MB` | integer, at least 1 | 10 |  | `BACKUP_LOG_MAX_MB` | Size at which backup.log is rotated. |
| `RESTORE_KEEP_OLD` | boolean | true |  | `RESTORE_KEEP_OLD` | Keep the replaced server folder after a restore. |
| `RESTORE_KEEP_OLD_DAYS` | integer, at least 0 | 7 |  | `RESTORE_KEEP_OLD_DAYS` | Days until cleanup deletes that kept folder. |
| `RESTORE_CARRY_OVER` | words | logs crash-reports ledger.sqlite |  | `RESTORE_CARRY_OVER` | Names copied from the live server into the restored one. |

## SERVER_CONTROL

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `USE_RCON` | boolean | `false` | `false` | `USE_RCON` | Send commands over RCON instead of the screen session. |
| `RCON_HOST` | string | `"localhost"` | `"localhost"` | `RCON_HOST` | Host the scripts reach RCON on. |
| `RCON_PORT` | number, 1 to 65535 | `25575` | `25575` | `RCON_PORT` | RCON port. |
| `RCON_PASSWORD` | string | `""` | `"replace-with-your-rcon-password"` | `RCON_PASSWORD` | RCON password; set your own. |

## NOTIFICATIONS

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `WEBHOOK_URL` | string | `""` | `"https://discord.com/api/webhooks/YOUR_ID/YOUR_TOKEN"` | `WEBHOOK_URL` | Discord webhook for notifications; empty turns them off. |
| `WEBHOOK_EVENTS` | list: `backup_complete`, `backup_failed`, `backup_skipped`, `server_start`, `server_start_failed`, `server_stop`, `server_restart`, `server_crash_loop`, `rollback_start`, `rollback_complete`, `update_start`, `update_complete`, `update_failed`, `storage_warning`, `mirror_export_failed`, `mirror_sync_complete`, `mirror_sync_failed` | `[]` | `["backup_complete","backup_failed","update_complete","update_failed","server_start","server_stop","storage_warning"]` | `WEBHOOK_EVENTS` | Events that send a notification. |

## RESTART_SCHEDULE

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `ENABLED` | boolean | `false` | `false` | `RESTART_ENABLED` | Restart the server on a schedule. |
| `INTERVAL_HOURS` | integer | `12` | `12` | `RESTART_INTERVAL_HOURS` | Hours between restarts: a divisor or a multiple of 24. |
| `SKIP_IF_EMPTY` | boolean | `true` | `true` | `RESTART_SKIP_IF_EMPTY` | Skip the warning when no players are online. |
| `WARN_SECONDS` | number, at least 5 | `30` | `30` | `RESTART_WARN_SECONDS` | Seconds players are warned before a restart. |

## API_SERVER

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `ENABLED` | boolean | `false` | `false` | `API_SERVER_ENABLED` | Set up the API wrapper that minecraft-bot talks to. |
| `PORT` | number, 1 to 65535 | `3000` | `3030` | `API_SERVER_PORT` | Port the API wrapper listens on. |
| `API_KEY` | string | `""` | `"replace-with-a-long-random-secret"` | `API_SERVER_KEY` | Shared secret, at least 32 characters (openssl rand -hex 32). |
| `SERVICE_USER` | string |  | `""` |  | Run the API wrapper as its own Linux user (docs/service-user.md). |

## MIRROR

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `ENABLED` | boolean | `false` | `false` | `MIRROR_ENABLED` | Turn the creative mirror on (docs/mirror.md). |
| `ROLE` | enum: `source`, `target` |  |  | `MIRROR_ROLE` | "source" is the survival server, "target" the creative server. |
| `REMOTE` | string |  |  | `MIRROR_REMOTE` | Target only: mcsync@address of the survival server. |
| `SSH_PORT` | integer, 1 to 65535 | 22 |  | `MIRROR_SSH_PORT` | Target only: SSH port of the survival server. |
| `SOURCE_MODE` | enum: `live`, `stage` | live |  | `MIRROR_SOURCE_MODE` | "live" pauses saving briefly; "stage" copies the backup staging mirror. |
| `EXPORT_AT` | string | 04:40 |  | `MIRROR_EXPORT_AT` | Source: time of the nightly export, HH:MM. |
| `PULL_AT` | string | 05:15 |  | `MIRROR_PULL_AT` | Target: time of the nightly pull, HH:MM. |
| `BWLIMIT_KIB` | integer, at least 0 | 40000 |  | `MIRROR_BWLIMIT_KIB` | Pull speed limit in KiB/s; 0 means none. |
| `PARITY` | enum: `warn`, `refuse`, `off` | warn |  | `MIRROR_PARITY` | What a difference in mods between the servers does. |
| `MIN_REGION_RATIO_PCT` | integer, 0 to 100 | 50 |  | `MIRROR_MIN_REGION_RATIO_PCT` | Refuse a snapshot with fewer region files than this share of the mirror. |
| `MAX_SNAPSHOT_GB` | integer, at least 0 | 0 |  | `MIRROR_MAX_SNAPSHOT_GB` | Refuse a larger snapshot; 0 means no limit. |
| `KEEP_SNAPSHOTS` | integer, at least 2 | 2 |  | `MIRROR_KEEP_SNAPSHOTS` | Source: snapshots to keep, at least 2. |
| `SYNC_MODS` | boolean | false; true for a target created by setup |  | `MIRROR_SYNC_MODS` | Target: run the source's mods. |
| `EXPORT_MODS` | boolean | true |  | `MIRROR_EXPORT_MODS` | Source: put its mods in the snapshots. |
| `PERMISSIONS` | boolean | true |  | `MIRROR_PERMISSIONS` | Target: install LuckPerms so every player may use /gamemode. |
| `DIMS` | list: `minecraft/overworld`, `minecraft/the_nether`, `minecraft/the_end` | minecraft/overworld |  | `MIRROR_DIMS` | Dimensions to mirror. |
| `EXTRAS` | list of strings | none |  | `MIRROR_EXTRAS` | Extra world folders to mirror, for example modplayerdata. |

## JAVA.SERVER

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `MAX_PLAYERS` | number, at least 1 | required | `10` |  | Player limit. |
| `MOTD` | string | required | `"A Minecraft Server"` |  | Text shown in the server list. |
| `SEED` | string | required | `""` |  | World seed; empty picks a random one. |
| `WHITELIST` | boolean | required | `false` |  | Only listed players may join. |
| `DIFFICULTY` | enum: `peaceful`, `easy`, `normal`, `hard` | required | `"normal"` |  | Game difficulty. |
| `PVP` | boolean | required | `false` |  | Players can hurt each other. |
| `FLIGHT_ENABLED` | boolean | required | `true` |  | Do not kick players for flying. |
| `ALLOW_CRACKED` | boolean | required | `false` |  | Accept clients without a Mojang account. Unsafe outside a private network. |
| `PORT` | integer, 1 to 65535 | `25565` | `25565` |  | Port the Minecraft server listens on. |

## JAVA.SERVER.VANILLA

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `VERSION` | string |  | `"latest"` |  | Minecraft version, or "latest". |
| `SNAPSHOT` | boolean |  | `false` |  | "latest" may pick a snapshot. |
| `USE_FABRIC` | boolean |  | `false` |  | Install the Fabric mod loader. |

## JAVA.SERVER.VANILLA.MODS

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `PERFORMANCE_MODS` | boolean |  | `true` |  | Fabric: install the performance mods. |
| `UTILITY_MODS` | boolean |  | `true` |  | Fabric: install the utility mods. |
| `OPTIONAL_MODS` | boolean |  | `false` |  | Fabric: install the optional mods. |
| `EXCLUDE` | list of strings |  |  |  | Mod slugs left out of the install. |

## JAVA.JAVA_ARGS_CONFIG

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `minMemory` | string | required | `"12G"` |  | Memory Java starts with. |
| `maxMemory` | string | required | `"12G"` |  | Most memory Java may use; keep it below the free memory of the computer. |
| `metaspaceLimit` | string | required | `"512M"` |  | Limit for Java class metadata. |
| `garbageCollector` | enum: `g1gc`, `zgc` | required | `"g1gc"` |  | Java garbage collector. |
| `enableStringDeduplication` | boolean |  | `true` |  | Let Java merge identical strings to save memory. |
| `miscFlags` | list of strings |  | `["-Dsun.rmi.dgc.server.gcInterval=9223372036854775807"]` |  | Further Java flags, added as written. |

## JAVA.JAVA_ARGS_CONFIG.g1gc

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `maxPauseMillis` | integer |  | `100` |  | Target length of a G1 pause in milliseconds. |
| `g1NewSizePercent` | integer |  | `30` |  | Smallest share of the heap for new objects. |
| `g1MaxNewSizePercent` | integer |  | `40` |  | Largest share of the heap for new objects. |
| `heapRegionSize` | string |  | `"16M"` |  | G1 region size. |
| `reservePercent` | integer |  | `20` |  | Heap share kept free as a reserve. |
| `heapWastePercent` | integer |  | `5` |  | Garbage share G1 may leave uncollected. |
| `mixedGCCountTarget` | integer |  | `8` |  | Mixed collections G1 spreads old regions over. |
| `initiatingHeapOccupancyPercent` | integer |  | `15` |  | Heap use that starts a marking cycle. |
| `survivorRatio` | integer |  | `32` |  | Size of eden compared with a survivor space. |
| `parallelRefProcEnabled` | boolean |  | `true` |  | Process references with several threads. |
| `disableExplicitGC` | boolean |  | `true` |  | Ignore collections that mods ask for. |
| `alwaysPreTouch` | boolean |  | `true` |  | Claim all heap memory at start. |
| `perfDisableSharedMem` | boolean |  | `true` |  | Do not write Java performance data to disk. |

## JAVA.JAVA_ARGS_CONFIG.zgc

| Key | Type and allowed values | Default | Example | `variables.txt` | What it does |
|---|---|---|---|---|---|
| `uncommitDelay` | string |  | `"1h"` |  | How long memory stays unused before ZGC returns it. |
| `uncommitDelayOnIdle` | string |  | `"30m"` |  | The same delay while the server is idle. |
| `heapReservePercent` | integer |  | `5` |  | Heap share ZGC keeps free. |
| `concurrentGCThreads` | integer |  | `2` |  | Threads ZGC collects with while the server runs. |
| `softMaxHeapSize` | string |  | `"12G"` |  | Heap size ZGC tries to stay under. |
