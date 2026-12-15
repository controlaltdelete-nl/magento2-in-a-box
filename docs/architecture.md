# Architecture

Pre-installed Magento 2 and Mage-OS Docker images for testing extensions. This page covers what the code does not tell you; read the Dockerfiles and workflows for the details.

## Layout

| Path | What it is |
|------|------------|
| `magento/Dockerfile-2.4` | Magento Open Source image, built from the `mirror.mage-os.org` project zip |
| `magento/Dockerfile-with-replacements` | Same, with `yireo/magento2-replace-all` applied to strip optional modules |
| `mage-os/Dockerfile` | Mage-OS image, built with `composer create-project` from `repo.mage-os.org` |
| `*/entrypoint.sh` | Runtime startup, identical in both folders |
| `*/scripts`, `*/templates` | Build and runtime helpers copied into the image |
| `tests/` | Playwright tests run against every built image |
| `Test/` | Example extension (`michielgerritsen/exampletest`) used as a CI smoke test |
| `examples/github` | Workflows for users of the images, not used by this repo's CI |

## Build

Everything runs in one big `RUN` layer so services can stay up during the install:

1. `./start-services` from the base image (MySQL, Elasticsearch, PHP-FPM, nginx).
2. Download and `composer update` Magento or Mage-OS, then `setup:install` with fixed credentials (`exampleuser` / `examplepassword123`).
3. Developer mode, optional sample data, 2FA disabled, static content deploy, `setup:di:compile`, reindex.
4. Create `/data/extensions` and register it as a Composer path repository, so users `docker cp` their module there and `composer require` it.
5. Install PHPStan and `bitexpert/phpstan-magento`, then clean caches and `.git` folders to shrink the image.

After that layer the integration test config templates are copied into `dev/tests/integration/etc/`, and `patch-phpunit-xml.php` generates `phpunit.xml` for the integration and unit suites, pointing at `/data/extensions/**/Test/{Integration,Unit}` with Allure removed.

## Runtime

`entrypoint.sh` starts the services, then writes config straight into `core_config_data` (base URL, Varnish, flat tables) so Magento only bootstraps once for a single `cache:flush`. In order, after the base URL and Varnish settings:

1. Every `/data/extensions/*/composer.json` that existed when the entrypoint started (so mounted, not `docker cp`-ed afterwards) and is not in the root `composer.json` yet gets `composer require <name>:@dev`, followed by one `setup:upgrade` (`AUTO_REQUIRE_EXTENSIONS=false` skips this).
2. `ADMIN_USER` / `ADMIN_PASSWORD` create or update an admin user through magerun2.
3. `CUSTOM_ENTRYPOINT_ONCE_COMMAND` or a mounted `custom-entrypoint-once.sh` runs when `/var/lib/mysql/.custom-entrypoint-once-done` is missing. The marker sits in the datadir on purpose, so a fresh database volume runs the hook again.
4. `CUSTOM_ENTRYPOINT_COMMAND` or a mounted `custom-entrypoint.sh`, then flat tables, 2FA, `cache:flush` and reindex.

It then creates `/tmp/entrypoint-ready`, which the `HEALTHCHECK` requires next to `mysqladmin ping` and a response on port 80. The script loops and exits when MySQL, Elasticsearch, PHP or Varnish dies, so the container stops instead of hanging. A failing step in 1 to 3 stops the services and exits 1.

On SIGTERM the entrypoint stops all supervisord programs and shuts MySQL down with `mysqladmin shutdown`. `mysqld_safe` ignores SIGTERM, so supervisord alone cannot stop MySQL cleanly; the `stop all` first keeps supervisord from restarting it once mysqld exits. The base image's `stop-services` is only used at build time.

## CI and publishing

| Workflow | Triggers | Builds |
|----------|----------|--------|
| `magento-2.4.yml` | PR, Monday 00:00, manual | Magento matrix, split into `build` and a frozen `build-legacy` because of GitHub's 256-entry matrix cap. A small `fast-track` job with the most used tags runs first; `build` and `build-legacy` wait for it, even when it fails. The manual run has a `FAST_TRACK_ONLY` option. Each entry calls `magento-2.4-build.yml` |
| `mage-os.yml` | PR, Monday 00:00, manual | Mage-OS matrix. Each entry calls `mage-os-build.yml` |
| `magento-with-replacements.yml` | PR, Monday 00:00, manual | Replacement variants |
| `check-new-versions.yml` | Daily 06:00, manual | Nothing; fails when a recent `magento/magento2` or `mage-os/mageos-magento2` tag is missing from the matrices |

None of them run on push. After merging to `master`, trigger the workflow by hand if the images should update before Monday.

Each matrix entry builds, starts the container, checks the webserver (Varnish randomly on or off), runs Playwright, installs the example module, runs `setup:di:compile`, runs `.github/scripts/phpstan-smoke.sh`, and checks with `.github/scripts/clean-stop-smoke.sh` that `docker stop` exits 0 with a clean MySQL shutdown. Every container is awaited with `.github/scripts/wait-for-healthy.sh`, which also proves the `HEALTHCHECK`. The Mage-OS jobs mount the example module instead of copying it, to cover the auto-require on boot. Only the `LATEST` Magento entry without sample data (amd64) runs `.github/scripts/proxy-smoke.sh`, which puts Caddy in front of the image with an https `URL`. Only on `master` does it push, to ghcr.io and to the deprecated Docker Hub names (see `AGENTS.md`). Docker Hub only ever gets the amd64 image.

Tags: `<php>-magento<version>[-sample-data]` or `<php>-mage-os<version>[-sample-data]`. Mage-OS and Magento entries with `MAIN_VERSION` also get `magento<version>` / `mage-os<version>`, entries with `LATEST` get `latest` / `latest-sample-data`. Those extra tags are ghcr.io only. Adding a version means adding matrix entries, a row in the README version matrix, and following the arm64 policy below.

### arm64

Entries with `ARM64: true` also build and test natively on `ubuntu-24.04-arm`. On `master`, each architecture pushes `<tag>-amd64` / `<tag>-arm64`, and a `publish` job runs `.github/scripts/publish-multi-arch.sh` to publish the real tags as one multi-arch image. It only runs when both architectures passed, so a failing arm64 build leaves last week's image in place instead of publishing a half one. Entries without the flag push amd64 exactly as before.

Policy, kept small because every flag adds a job per weekly run:

- **Magento:** the newest patch of every release line Adobe still supports.
- **Mage-OS:** the newest release of the current and the previous major.
- Only the `MAIN_VERSION` entries (default PHP), with and without sample data. Never `build-legacy` or the replacements variant.

When adding a version: a new patch takes the flag over from the previous patch in its line; a new line or major gets the flag, and a line leaves when Adobe drops support (Mage-OS: when it is two majors behind). Update the tag list in the README "Apple Silicon and ARM runners" section in the same PR.

## Gotchas

- **Base image lives elsewhere.** nginx, PHP-FPM, MySQL, search, Varnish and `start-services` come from `ghcr.io/controlaltdelete-nl/magento2-docker-base-images/magento2-base-image`. It is multi-arch, so a local build on Apple Silicon produces an arm64 image; pass `--platform linux/amd64` to match what most tags ship.
- **Scripts are duplicated on purpose.** Magento builds use `magento/` as the Docker build context and Mage-OS uses `mage-os/`, so neither can see the other's files. A fix to a shared script or to `entrypoint.sh` usually needs to land in both folders.
- **Mage-OS gets less testing than Magento.** The Magento workflows run the example integration test; `mage-os-build.yml` installs the example module but never runs phpunit. No workflow exercises the unit suite or GraphQL.
- **Version-specific workarounds.** `apply-2.4-patches.php` pins `webonyx/graphql-php` below 15.31.0 for Magento 2.4.6 to 2.4.8 (reason not recorded) and is not applied to Mage-OS. `bitexpert/phpstan-magento` 0.40 to 0.43 is excluded because of https://github.com/bitExpert/phpstan-magento/issues/356; `phpstan-smoke.sh` guards against a regression. All three Dockerfiles add a root `conflict` on `colinmollenhour/cache-backend-file >=1.4.9` before the first `composer update`, because 1.4.9 makes the integration test framework of Magento 2.4.7/2.4.8 and Mage-OS 1.x/2.x fail on a silenced warning (https://github.com/colinmollenhour/Cm_Cache_Backend_File/issues/43). The conflict stays in the image's `composer.json`, so a later `composer require` by a user can't pull it back in either. Narrow it to the broken versions once a fixed release is out.
- **Most of `magento/scripts` is legacy.** `patch-AC2855.php`, `downgrade-monolog.php`, `remove-paypal-braintree.php`, `upgrade-to-composer-2.php` and most of `apply-2.4-patches.php` only act on Magento 2.4.0 to 2.4.5.
- **Unused files.** `magento/scripts/enable-flat-catalog` is copied into the image but the entrypoint enables flat tables with SQL instead. `mage-os/templates/memory-limit-php.ini` and `*/scripts/install-sample-data` are not referenced anywhere.
