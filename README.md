# insula-moodle

Moodle for the [Insula](https://github.com/insulahq/insula) hosting platform: one
image per Moodle point release of the current long-term-support line, published as
`ghcr.io/sbuchweitz/insula-moodle:<version>` (e.g. `5.3.1`), plus the Insula catalog
entry that deploys it.

It is built for one operator's needs and kept small on purpose; it is not meant to
compete with general-purpose Moodle images.

- **Runtime:** the Official Catalog's `apache-php` image, with its PHP extensions,
  `PHP_*` settings, real-client-IP handling and weekly base patching.
  - PHP is 8.4, because Moodle 5.3 supports 8.3 and 8.4 only.
- **Documents:** LibreOffice (through a small `unoconv` shim), Ghostscript, poppler,
  graphviz and aspell. With these, Annotate PDF and document conversion work in web
  requests as well as in cron.
- **Bundled plugin:** `local_bbbrecordingsync` resolves BigBlueButton recordings
  stuck after a server change. BBB's own task schedules are also toned down.
- **Database:** none bundled. Point `DB_*` at a MariaDB, MySQL or PostgreSQL database
  in the tenant.
- **Your files:** code, add-on plugins, `moodledata` and site settings all live on the
  deployment's volume. You can reach them in the file manager and over SFTP.

## Versions and upgrades

Each Moodle point release is its own catalog version with its own image tag. A tag's
Moodle code never changes. The weekly rebuild only brings operating-system and PHP
patches for the newest two releases of each line.

**Moodle is upgraded only when someone changes the deployment's version in Insula**
(the Upgrade button):

- The entry is `versionLockMode: "strict"`, so Insula's auto-upgrade never touches it.
- A restart on the same tag finds the code on the volume identical to the image's,
  and does nothing.

When the version does change, the container's start-up does the following before
Apache starts, so no request ever reaches a half-upgraded site. Meanwhile visitors get a
"This site is being updated" page (HTTP 503 with `Retry-After`) that names the current
step and refreshes itself; it never shows the Moodle version. The same page appears
during a fresh install and while the database is not reachable yet, never on an ordinary
restart.

1. Dump the database to `backups/db-before-<release>-<time>.sql.gz`.
2. Build the new code tree next to the old one: this release's code plus every add-on
   plugin from the old tree. "Add-on" means any directory with a `version.php` that
   core does not ship. Plugins are moved under `public/` when coming from Moodle 5.0
   or older.
3. Swap the trees. The old one is kept in `backups/code-previous/`.
4. Run Moodle's `admin/cli/upgrade.php`, then purge caches.

New point releases appear by themselves. The weekly build finds a new Moodle release,
builds it, and tests an upgrade from the previous release to it (including a refusal
and an undo). Only then does it add the release to the catalog entry. Insula offers it as
an upgrade after its next sync of this repository: turn on the repository's daily
auto-sync under Applications → Repositories (it starts switched off), or click **Sync**.

A new long-term-support line (5.3 → next LTS) is added to `moodle/manifest.json` by
hand, because which versions may jump to it is a decision.

### When an upgrade fails

- **Moodle refused before changing anything.** Examples: the database server is too
  old, or an add-on plugin's dependency is missing.
  - The previous code is put back and the database is untouched; its fingerprint is
    compared before and after.
  - The container exits with the reason, and Insula shows the deployment as failed,
    with that reason as its error.
  - Fix the cause, or roll the version back in Insula. Retries reuse the existing
    dump.
- **It failed after the database changed.** The container keeps refusing to start
  until a person decides, and `backups/UPGRADE-FAILED.txt` explains the options:
  - **Retry:** fix the cause (often an add-on plugin; it is in `code/`), then delete
    `UPGRADE-FAILED.txt`. Moodle continues from the last step it completed.
  - **Undo:** roll the version back in Insula, then create an empty file
    `backups/RESTORE-PREVIOUS`. The next start restores the database from the dump
    and puts `backups/code-previous` back.
- **A pod is killed during a fresh install.** If it had not created any tables yet,
  the install simply runs again. Otherwise the partial site is never taken for a
  real one: the start refuses, and `UPGRADE-FAILED.txt` says to drop the half-created
  tables and delete the file.
- **A pod is killed during an upgrade.** The next start sees the in-progress record.
  - Database unchanged: the old code is put back and the upgrade runs again.
  - Database changed: it is treated as a failed upgrade (above).
- **An older image starts against an upgraded site** (Insula's rollback button, after
  a successful upgrade). It refuses: Moodle cannot run older code against an upgraded
  database. Use the undo steps above.

## The volume

```
code/              Moodle + add-on plugins (web root: code/public)
moodledata/        Moodle's data directory (not reachable over HTTP)
config-local.php   your own Moodle settings, kept across upgrades (optional)
backups/           pre-upgrade database dump, previous code, failure notes
```

`code/config.php` belongs to the image and is rewritten on every start. Put any
settings of your own in `config-local.php`, as `$CFG->name = value;` lines. The
platform's settings below always win over it.

## Settings

All settings are fields in Insula's deployment form. Defaults live in the image, so an
untouched field gets the default shown.

| Variable | Default | |
|---|---|---|
| `MOODLE_WWWROOT` | required | Public URL, e.g. `https://learn.example.com` |
| `DB_TYPE` | `mariadb` | `mariadb`, `mysqli` (MySQL) or `pgsql` |
| `DB_HOST`, `DB_NAME`, `DB_USER`, `DB_PASSWORD` | required | The tenant's database deployment |
| `DB_PORT` | 3306 / 5432 | |
| `DB_PREFIX` | `mdl_` | A moved site keeps the prefix from its `config.php`; `-` (a single dash) for a site whose tables have no prefix, which then needs a database of its own |
| `DB_COLLATION` | `utf8mb4_unicode_ci` | MariaDB/MySQL: the collation of the site's tables, which Moodle also gives every table it creates later. Insula creates databases with the default; a moved site often uses `utf8mb4_general_ci` (the old `config.php`'s `dboptions['dbcollation']` says which). An upgrade with a mismatch is refused and names the value; a normal start only warns |
| `MOODLE_BBB_SERVER_URL`, `MOODLE_BBB_SHARED_SECRET` | empty | Optional, both or neither: pins BigBlueButton so it cannot be edited (editing it in Moodle resets every recording) |
| `MOODLE_CRON` | `true` | Moodle cron inside the container, every minute |
| `MOODLE_ADMIN_USER`, `MOODLE_ADMIN_EMAIL`, `MOODLE_SITE_NAME`, `MOODLE_LANG` | `admin`, –, `Moodle`, `en` | **Install only**, ignored afterwards |
| `MOODLE_ADMIN_PASSWORD` | generated by Insula | **Install only** |
| `PHP_MEMORY_LIMIT` | `256M` | |
| `PHP_UPLOAD_MAX_FILE_SIZE`, `PHP_POST_MAX_SIZE` | `100M` | |
| `PHP_MAX_EXECUTION_TIME` | `99` | |
| `PHP_MAX_INPUT_VARS` | `5000` | Moodle's minimum |
| `PHP_DATE_TIMEZONE` | `UTC` | |
| `PHP_FPM_PM_MAX_CHILDREN` | `5` | Concurrent requests; each may use up to `PHP_MEMORY_LIMIT` |
| `PHP_FPM_PM_CONTROL`, `PHP_FPM_PM_MAX_REQUESTS`, `PHP_OPCACHE_MEMORY_CONSUMPTION` | `ondemand`, `500`, `128` | Advanced |

**Memory.** The catalog entry asks for 512 Mi, which is what the sites this image was
built for run on with 5 PHP workers. A busier site needs more workers, and more memory
along with them; one with 20 workers runs on 1 Gi. Installing, upgrading and moving a
site need less than serving it. In the integration tests under a 512 Mi limit, the
most any step used beyond page cache was about 260 Mi (document conversion with cron
running), and nothing was killed for memory.

**Set by the platform and locked in Moodle's admin UI:**

- **Database, URL and data location:** the database settings, `wwwroot`, `dataroot`.
- **`sslproxy`:** on for an https URL, because TLS ends at Insula's ingress.
- **`routerconfigured`:** Apache sends missing paths to `r.php`.
- **`localcachedir`:** on the container's own disk.
- **`preventexecpath`, plus the paths to `gs`, `pdftoppm`, `unoconv`, `dot`, `du`,
  `python3` and `aspell`:** an admin cannot point Moodle at another binary.
- **`debugdisplay = 0`:** debug output in pages breaks Moodle's JSON responses, and
  debug messages still reach the pod log.

**Left to Moodle's UI on purpose:** outgoing mail (SMTP), themes, authentication,
caching and everything else Moodle stores in its database. A restart never rewrites
any of it.

## Moving an existing site onto this image

The old site stays exactly as it is until you switch its domain over, so it is your
fallback at every step: turn its maintenance mode off and it is back.

**Before you start:**

- **Database server.** It must meet the target release's minimum: for Moodle 5.3,
  MariaDB 11.4, MySQL 8.4 or PostgreSQL 17. A site on an older server is refused
  before anything changes. Upgrade the database server first.
- **Add-on plugins.** Look up each add-on in the
  [plugins directory](https://moodle.org/plugins) for a version that supports the
  target release. Moodle still upgrades an add-on whose `version.php` names only
  older releases, but its code may not work on the new one.
  - Newer version available: you put it in during step 4.
  - None available, and the plugin is not used: uninstall it from the old site first
    (Site administration → Plugins → Plugins overview).
  - None available, and the plugin is used: wait, or test the moved site without it.
- **Plugins Moodle removed but the site never uninstalled.** Site administration →
  Notifications on the old site lists them as "to be deleted" or "missing from disk".
  Uninstall them there first. A notification output among them (Jabber, removed in
  Moodle 4) stops Moodle half way through the upgrade, so the start-up refuses such a
  site before changing anything and names the command that removes it.
- **Room on the volume.** The copy needs about the size of the database, plus
  `moodledata/` without its file store, plus 1.5 GB for the code. The file store
  (`moodledata/filedir`, usually most of the data) costs nothing when it is
  hard-linked (step 4). The database copy lives with the database server, often on
  the same volume.
- **Memory.** Give the new deployment the memory the old one has. If the tenant's
  quota cannot hold both, stop the old deployment while the new one starts. It is
  frozen anyway, and starting it again is the fallback.

**Steps:**

1. **Freeze the old site.** Turn on maintenance mode
   (`php admin/cli/maintenance.php --enable`) so nothing changes while you copy.
2. **Copy the database** into a new, empty database (`mysqldump old | mysql new`).
   Keep the old one untouched as your fallback.
3. **Create the Moodle deployment** in Insula, on a folder of the tenant's volume:
   - `DB_*` pointing at the new database;
   - `DB_PREFIX` = the old `config.php`'s `$CFG->prefix`, or `-` if that is `''`;
   - `DB_COLLATION` = the collation of the old site's tables (its `config.php`'s
     `dboptions['dbcollation']`, often `utf8mb4_general_ci` on older sites);
   - `MOODLE_WWWROOT` = the site's URL;
   - the old deployment's `PHP_*` settings that differ from the defaults (upload and
     post size, memory limit, execution time, `PHP_MAX_INPUT_VARS`, timezone, PHP
     workers): only `config.php` moves with the site, not these;
   - its memory: see above.

   Stop it right after it is created.
4. **Copy the files** into the deployment's folder: the old code tree into `code/`
   (with its `config.php` and add-on plugins), the old data directory into
   `moodledata/`. Hard-link the file store instead of copying it: Moodle never
   changes a stored file, it only adds and removes whole files, so the two sites can
   share them. Run this as root in a shell that sees the tenant's whole volume, for
   example a temporary pod that mounts it (both folders must be on the same volume).
   Give that pod at least 512 Mi: walking a large file store costs kernel memory, and
   the pod is charged for it.

   ```sh
   OLD_CODE=runtime/apache-php-office/moodle/moodle   # the old site's code tree
   OLD_DATA=runtime/apache-php-office/moodle/data     # the old site's data directory
   NEW=sites/moodle                                   # the new deployment's folder
   cp -a "$OLD_CODE" "$NEW/code"
   mkdir "$NEW/moodledata"
   for e in "$OLD_DATA"/* "$OLD_DATA"/.[!.]*; do
     [ -e "$e" ] || continue
     case "${e##*/}" in
       filedir) cp -al "$e" "$NEW/moodledata/" ;;   # hard links: no extra space
       *)       cp -a  "$e" "$NEW/moodledata/" ;;
     esac
   done
   chown -R 33:33 "$NEW/code"; chown 33:33 "$NEW/moodledata"
   ```

   Replace each add-on that has a newer version with that version's folder, at the
   same place in `code/` (for example `code/local/bulkenrol`).
5. **Start the deployment.** The start-up recognises the moved site and then:
   - turns its `config.php` into `config-local.php`: platform-owned settings are
     dropped, everything else is kept, and paths into the old data directory are
     moved;
   - keeps the original as `backups/config.php.orig`;
   - clears the maintenance flag that came along with `moodledata/` (the old site
     stays frozen);
   - upgrades the site to this release (Moodle 4.4 or later upgrades to 5.3
     directly).

   If `DB_PREFIX` does not match the old `config.php`, or `DB_COLLATION` the
   collation of the site's tables, the start refuses before the upgrade begins and
   names the value to set. Left mismatched, the upgrade would create Moodle's new
   tables in a second collation, and queries comparing text across the two fail
   with "Illegal mix of collations". A site that already runs is only warned about
   on a normal restart, and so is one whose tables are already mixed: Moodle's
   `php admin/cli/mysql_collation.php --collation=…` (run in `code/`) converts the
   rest.
6. **Check the site, then switch the domain's route** to the new deployment. Remove
   the old deployment once you are satisfied. Removing it frees only what the new
   site no longer uses: files the two share stay, because the new site still links
   to them.

## Development

```sh
tests/unit/test-tree.sh            # code-tree logic (no docker)
tests/unit/test-config.sh          # env validation, config rendering, config.php conversion
tests/unit/test-bbbrecordingsync.sh  # which BigBlueButton replies count as an answer
tests/unit/test-plugin-history.sh  # the plugin-history check below
scripts/validate.py                # catalog entry vs. releases.json and the rules above
scripts/check-plugin-history.py    # no release bundles an older plugin than an earlier one
scripts/check-bundled-plugins.sh <image>  # the image bundles plugins/ as on this checkout
scripts/build-context.sh 5.3.1 /tmp/ctx > /tmp/args          # prints MOODLE_VERSION=… MOODLE_SHA256=…
docker build $(sed 's/^/--build-arg /' /tmp/args) -t insula-moodle:5.3.1 /tmp/ctx
scripts/check-office-tools.sh <image>
IMG_OLD=<older image> IMG_NEW=<next point release> tests/integration/run.sh [track…]
MOODLE_MEMORY=512m … tests/integration/run.sh       # under a memory limit, with a usage report
```

The integration tests run real Moodle images against real MariaDB and PostgreSQL
servers through the docker API, so they also work against a remote daemon. The tracks
are:

- `install`: fresh install, restart, settings
- `upgrade`: point upgrade, refusal before change, downgrade
- `sticky`: failure after the database changed, then retry
- `undo`: `RESTORE-PREVIOUS`
- `interrupt`: killed upgrades
- `inputs`: bad settings and dangerous states
- `pgsql`: PostgreSQL
- `migrate`: a Moodle 5.0 site moved from `apache-php-office`, and a refusal on
  MariaDB 10.11
- `noprefix`: a moved site with no table prefix, its file store hard-linked within one
  volume; the old site's files must stay intact while the new site adds and removes
  files
- `leftovers`: a moved site with a dead notification output (refused before any
  change), then a failed upgrade that succeeds on the retry and leaves maintenance mode
- `collation`: a site whose tables use another collation than `DB_COLLATION`
  (an upgrade refused before it starts, a plain restart only warned), the upgrade with
  the right value, and an already mixed site (a warning)
- `bbb`: the recording-sync plugin against a stand-in BigBlueButton server in both
  reply dialects and while it is down, and the request load before and after. The
  problem is shown with plugin 1.0 (a fixture, whatever the images bundle); the current
  `plugins/` copy then goes in as the site's own copy, versioned above both images'
  bundled ones, and the upgrade must keep it
- `office`: conversion and annotation inside web requests, and the real client IP

The tests read both Moodle versions from the images, so any two consecutive point
releases can be compared.

`releases.json` records each release's tarball checksum and the commit whose
`plugins/` that release bundles. Rebuilding a tag later therefore reproduces exactly
the same code. A new point release pins the commit it was built from, so it bundles
`plugins/` as it is then (the BigBlueButton recordings fix 1.1 from 5.3.2 on). Two
checks keep it that way: the build of a new release fails unless its image bundles
every plugin at the version in `plugins/` (`check-bundled-plugins.sh`), and CI fails if
any release bundles an older plugin than an earlier release did
(`check-plugin-history.py`). A plugin fixed after a release reaches that release's
sites with the next point release, or earlier as the site's own copy in
`code/public/<type>/<name>` followed by an upgrade; the lifecycle keeps a site's copy
across upgrades while it is newer than the image's.

## Licence

GPL-3.0-or-later, like Moodle itself. `tree.sh`'s add-on plugin detection and parts of
the unit tests are ported from [erseco/alpine-moodle](https://github.com/erseco/alpine-moodle)
(MIT); see [THIRD_PARTY.md](THIRD_PARTY.md).
