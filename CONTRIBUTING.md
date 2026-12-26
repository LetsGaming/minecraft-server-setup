# Contributing

## What runs where

The **checkout** is this repository. It installs and migrates: `main.sh`, `migrate.sh`, `mirror.sh`, `src/` and `migrate-lib/` run from here. The **target folder** is `$HOME/<TARGET_DIR_NAME>/`, where the server lives. It holds `instances/<instance>/` (server files and world), `scripts/<instance>/` (a copy of `src/scripts/`), `services/api-server/` (a release of another repository, pinned in `api-server-release.json`), `backups/<instance>/` (unless `BACKUPS.BACKUPS_PATH` names another folder) and, with the optional creative mirror, `mirror/`. Cron, systemd timers and the API wrapper run the copies in `scripts/<instance>/`. An edit in the checkout changes nothing on an installed server until `migrate.sh` copies it there.

## How a setting flows

1. `variables.json` (repository root, git-ignored) is the input. `variables.example.json` is the template. The setup wizard writes the file with `src/wizard/config_writer.sh`.
2. `src/setup/common/schema.js` defines every key once: path, type, default, limits, description and its name in `variables.txt`. [docs/configuration.md](docs/configuration.md) is generated from it.
3. `src/setup/common/loadVariables.js` validates the file against the schema. Rules that depend on several keys live there.
4. `src/setup/variables/set_common_variables.js` writes `src/scripts/common/variables.txt` (`KEY="value"` lines), in the order of the schema.
5. `src/setup/structure/copy_scripts.sh` copies it with the scripts to `scripts/<instance>/common/variables.txt`. Setup then deletes the copy in the checkout.
6. At runtime, `src/scripts/common/load_variables.sh` sources it and sets defaults. Most shell scripts get it through `common/server_control.sh`.

Setup shell code reads `variables.json` with `read_config` (`src/common/config.sh`): one node call for all the keys a function needs.

Other readers of the installed file: Node tools parse it with `src/scripts/update/lib/variables.js`. `common/webhook.sh`, `manage.sh`, `mirror.sh`, `create_restart_job.sh`, `create_service.sh` and `service_user.sh` also read it. If you change the file format, check all of them.

Exceptions:

- `instances/<instance>/variables.txt` is a different file with Java settings. `set_server_variables.js` and `set_vanilla_server_variables.js` write it. The instance's `start.sh` (from `src/vanilla/start.sh`) sources it.
- `server.properties` comes from `set_server_properties.js`.
- Some setup code reads `variables.json` directly (`download_server.js`, `install_java.js`, `download_utils.js`).
- A change to `variables.json` does not reach an installed server by itself.

## Where code lives

| Folder or files | What it owns |
| --- | --- |
| `main.sh`, `migrate.sh`, `mirror.sh` | Entry points: new install, update of an install, creative mirror |
| `src/common` | Shell libraries for `main.sh`: arguments, prompts, checks. The setup itself: `setup.sh` (install steps, server start, shared globals), `preflight.sh` (`variables.json` exists, `--check`), `api_setup.sh` (API wrapper), `mirror_setup.sh` (creative mirror), `rollback.sh` (undo a failed setup) |
| `src/wizard` | Default and Guided routes: questions, validators, config writer, summary |
| `src/setup` | Install steps: config validation, downloads, folders, `variables.txt`, services, timers, cron, API wrapper |
| `src/vanilla` | Vanilla and Fabric only: Java, server jar, mod lists, the instance's `start.sh` |
| `src/scripts/*.sh` | Runtime commands: start, shutdown, restart, rollback, maintenance, `manage.sh` |
| `src/scripts/common` | Runtime libraries: variables, server control, RCON, webhooks, locks |
| `src/scripts/backup` | Backup, restore, cleanup; `automation/` holds the timer and cron entry points, `lib/` the parts |
| `src/scripts/misc` | Status, doctor, chunk loading, Xaero config |
| `src/scripts/update` | Node tools for mod and server updates (own `package.json`) and `upgrade.sh`. `lib/serverTypes.js` lists the server types |
| `src/scripts/world` | Chunk pruning (Node) |
| `src/mirror` | Creative mirror: export, pull, prepare, root helper |
| `migrate-lib` | Phases of `migrate.sh` and migrations of files on the server |
| `tests` | `shell/` (tests, `lib/` fixtures, `shims/` fake commands), `js/` (node:test), `bench/` |

## Running tests

On Linux, from the repository root, after `npm ci`:

```bash
bash tests/shell/run.sh test_server_control.sh   # one shell file
bash tests/shell/run.sh                          # all shell files, then all node tests
node --test tests/js/loadVariables.test.cjs      # one node test file
# CI also runs these two (real rsync and zstd, then umask 002):
MC_TEST_REAL_TOOLS=1 bash tests/shell/run.sh test_backup.sh test_restore.sh test_rollback.sh test_cleanup.sh test_run_backup.sh test_mirror_export.sh test_mirror_pull.sh
bash -c 'umask 002 && MC_TEST_REAL_TOOLS=1 bash tests/shell/run.sh test_backup.sh test_run_backup.sh'
shellcheck -S warning $(find . -name '*.sh' -not -path '*/node_modules/*')
```

On Windows (use Git Bash) or macOS, run them in a container. Build the image once:

```bash
docker build -t mcsetup-dev - <<'EOF'
FROM node:24-slim
RUN apt-get update && apt-get install -y rsync zstd acl jq screen util-linux unzip zip shellcheck sudo openssh-client \
 && useradd -m dev && echo 'dev ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/dev
USER dev
WORKDIR /home/dev/repo
EOF
```

Then, from the repository root. It tests a copy of your working tree and does not write to it:

```bash
MSYS_NO_PATHCONV=1 docker run --rm --init -v "$PWD:/src:ro" mcsetup-dev bash -c 'tar -C /src --exclude=./node_modules --exclude=./.git -cf - . | tar -xf - && npm ci && bash tests/shell/run.sh'
```

Replace the last command (`bash tests/shell/run.sh`) with any command above. CI uses Node 22 and also runs `npm audit --omit=dev` in the root and in `src/scripts/update`. Some cases print `skip` with a reason. That is not a failure.

A shell test is a `test_*` function in `tests/shell/test_*.sh`. The file ends with `run_tests`.

## Recipes

Add a test and a `CHANGELOG.md` entry in every case.

### Add a config key (example: `RESTART_SCHEDULE.WARN_SECONDS`)

1. `src/setup/common/schema.js`: add one entry. The fields are described at the top of the file.

   ```js
   {
     path: "RESTART_SCHEDULE.WARN_SECONDS",
     type: "number",
     min: 5,
     txt: "RESTART_WARN_SECONDS",
     default: 30,
     error: "RESTART_SCHEDULE.WARN_SECONDS must be at least 5.",
     description: "Seconds players are warned before a restart.",
   },
   ```

   This covers validation, the `variables.txt` line, the line `migrate.sh` appends to installed files and the reference.
2. `variables.example.json`: add the key.
3. `src/scripts/common/load_variables.sh`: export it with the same default, so an old `variables.txt` still works.
4. Use it in the script that needs it (`src/scripts/smart_restart.sh`; `backup/automation/scheduled_restart.sh` passes it as `--warn`).
5. Regenerate the reference and, if the key has a `txt` name, the expected output files (on Linux or in the container), then read the diff:

   ```bash
   node src/setup/common/generateConfigDocs.js
   UPDATE_GOLDEN=1 node --test tests/js/goldenOutput.test.cjs
   ```
6. `tests/js/loadVariables.test.cjs`: cover a limit that has its own logic.

### Add a `main.sh` flag (example: `--no-backup`)

1. `main.sh`: add it to `ARG_OPTS` (or `ARG_VALUE_OPTS` if it takes a value) and to `ARG_ORDER`. `--help` is generated.
2. `src/common/flags.sh`: handle it for `--y` (`set_flags_from_defaults`) and for the prompt (`prompt_for_flags`).
3. `src/wizard/route.sh`: in `wizard_apply_flags`, decide how the flag and the wizard answer combine.
4. `src/common/setup.sh`: act on the variable (`run_optional_setup`).
5. `src/wizard/summary.sh`: show the effect in the summary and the final screen.
6. `tests/shell/test_main_flow.sh`: it lists every flag and the declared order; update both.
7. `tests/shell/test_setup_flags.sh`: cover the behaviour.
8. `readme.md`: add the flag to the table.

### Add a runtime script (example: `smart_restart.sh`)

1. `src/scripts/<name>.sh`: the script. Source `common/server_control.sh`. Call `acquire_operation_lock` (from `common/utils.sh`, see `smart_restart.sh`) if it must not run during a backup, restore or upgrade.
2. `src/scripts/manage.sh`: add a command, if operators should call it that way.
3. `src/setup/management/service_user.sh`: if the API wrapper calls it, add it to `su_sudoers_content` with the exact arguments the wrapper passes. A rule with arguments matches only those.
4. `docs/sudoers-setup.md`: add the same rule to the hand-written copy.
5. `tests/shell/test_service_user.sh`: assert the rule.
6. `migrate-lib/verify.sh`: add it to the list if an install is broken without it. `migrate-lib/report.sh` lists new features.
7. `src/common/setup.sh`: if it needs systemd, add it to `print_no_systemd_notice`.
8. `tests/shell/test_server_control.sh` (or a new test file): test it.
9. `readme.md`: add it to the script table.

`copy_scripts.sh` and `migrate.sh` pick up new files on their own. The test fixture (`tests/shell/lib/fixture.sh`) copies only `backup/`, `common/`, `misc/` and the top-level `*.sh`. The wrapper itself must be changed in its own repository. On an installed server, new rules apply only after `service_user.sh` runs again.

### Add a wizard question (example: `mirror_seed`)

1. `src/wizard/manifest.sh`: add one `_wm` record (JSON path, type, widget, default, route, validator, `when`).
2. `src/wizard/validators.sh`: add the validator, if none fits (`validate_mirror_seed`).
3. `variables.example.json`: add the key. The writer merges answers into this file.
4. `src/setup/common/schema.js`: add the key (see "Add a config key").
5. The consumer: `run_mirror_setup` in `src/common/mirror_setup.sh` passes the seed to `mirror.sh prepare`.
6. `src/common/mirror_flags.sh` and `src/setup/management/apply_mirror_flags.js`: only if a flag can give the same answer (`--mirror-seed`).
7. `src/wizard/summary.sh`: only if the summary must show it (the seed is not shown).
8. `tests/shell/test_wizard_validators.sh`, `tests/shell/test_wizard_engine.sh`: test the validator and when the question appears.
9. `tests/shell/test_guided_route.sh`, `test_default_route.sh`: whiptail replies are matched by position, so a new question shifts them.

`engine.sh` and `config_writer.sh` need no change for a normal key. A record with JSON path `-` does: see `_CW_PSEUDO_IDS`. The Default route does not ask manifest questions.

## Conventions

- Commits: Conventional Commits without scope, `type: lowercase imperative summary` (feat, fix, refactor, chore, docs, test, perf).
- For a fix, write the failing test first.
- Add a `CHANGELOG.md` entry under `[Unreleased]`.
- Error handling: an entry script (run directly) sets `set -euo pipefail` (`-Eeuo` with an `ERR` trap). A sourced library sets no shell options. Where a command may fail, say so: `|| true`, `|| warn ...` or `if`. With `pipefail`, do not pipe a command into `grep -q` or `head` if its status matters; read its output into a variable first. `tests/shell/test_shell_options.sh` checks every script and lists the exceptions with their reasons. Do not add `-u` or `pipefail` to a listed script without tests for the paths it takes. A new library goes into the list of libraries in that test.
- Output: status lines are `[LEVEL] text` with `INFO`, `WARN`, `ERROR` or `OK`, and warnings and errors go to stderr. Use `info`, `ok`, `warn`, `error` from `src/scripts/common/out.sh` (timestamped logs: `out_line`) or `src/scripts/update/lib/out.js`. Do not define a prefix function of your own; `tests/shell/test_out.sh` lists the exceptions.
