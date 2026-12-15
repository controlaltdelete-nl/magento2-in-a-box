# Magento 2 in-a-box

> **Use the GitHub Container Registry images.** The images are published as `ghcr.io/controlaltdelete-nl/magento2-in-a-box/magento-project-community-edition` and `ghcr.io/controlaltdelete-nl/magento2-in-a-box/mage-os-community-edition`. The Docker Hub images under `michielgerritsen/` (`michielgerritsen/magento-project-community-edition`, `michielgerritsen/mage-os-community-edition`) are deprecated. They only get the fully qualified tags, no `latest` or short tags. Replace `michielgerritsen/` with `ghcr.io/controlaltdelete-nl/magento2-in-a-box/` and keep the same tag.

Do you quickly need a up & running Magento environment for testing? That is exactly what this repository is about. Run a full pre-installed Magento 2/Mage-OS environment with a single command:

**Magento 2:**
```
docker run -d --rm \
    --name=magento \
    -p 1234:80 \
    -e URL=http://localhost:1234/ \
    ghcr.io/controlaltdelete-nl/magento2-in-a-box/magento-project-community-edition:php85-fpm-magento2.4.9
```

**Mage-OS:**
```
docker run -d --rm \
    --name=mage-os \
    -p 1234:80 \
    -e URL=http://localhost:1234/ \
    ghcr.io/controlaltdelete-nl/magento2-in-a-box/mage-os-community-edition:php85-fpm-mage-os4.2.0
```

Run the command and wait until `docker ps` shows the container as `healthy`, then you can access Magento/Mage-OS on this URL:

```
http://localhost:1234/
http://localhost:1234/admin

Username: exampleuser
Password: examplepassword123
```

Two-factor authentication is disabled by default. You can choose between a bunch of PHP and Magento versions. The the [version matrix](#version-matrix) for all options. Each combination is built with and without Sample Data. Add `-sample-data` to the tag to include it.

## Usage

### Docker CLI

**Magento 2**
```
docker run -d --rm \
    --name=magento \
    -p 1234:80 \
    -e URL=http://localhost:1234/ \
    ghcr.io/controlaltdelete-nl/magento2-in-a-box/magento-project-community-edition:php85-fpm-magento2.4.9
```

**Mage-OS**
```
docker run -d --rm \
    --name=mage-os \
    -p 1234:80 \
    -e URL=http://localhost:1234/ \
    ghcr.io/controlaltdelete-nl/magento2-in-a-box/mage-os-community-edition:php85-fpm-mage-os4.2.0
```

### Docker Compose

**Magento 2**
```
version: '3'
services:
  magento:
    container_name: magento
    image: ghcr.io/controlaltdelete-nl/magento2-in-a-box/magento-project-community-edition:php85-fpm-magento2.4.9
    ports:
      - 1234:80
    environment:
      - URL=http://localhost:1234/
```

**Mage-OS**
```
version: '3'
services:
  mage-os:
    container_name: mage-os
    image: ghcr.io/controlaltdelete-nl/magento2-in-a-box/mage-os-community-edition:php85-fpm-mage-os4.2.0
    ports:
      - 1234:80
    environment:
      - URL=http://localhost:1234/
```

## Parameters

These are all optional and only required when you want to run the container to access the web interface.

| Parameter | Info  |
| --- | --- |
| `-p 1234:80` | Make the webserver available at port 1234. Optional if you do not need to visit Magento in the browser. |
| `-p 3307:3306` | Make the MySQL database available at port 3307. Optional if you do not need to access the database. |
| `-e URL=http://localhost:1234/` | Should match the port mapped to port 80 |
| `-e FLAT_TABLES=false` | Enable the flat tables on startup? |
| `-e ENABLE_VARNISH=false` | Enable Varnish full page cache on startup? When enabled, Varnish listens on port 80 and the PHP server moves to port 8080. |
| `-e ADMIN_USER=admin` `-e ADMIN_PASSWORD=secret123` | Create this admin user on startup, or update its password when it already exists. Set both or neither. `exampleuser` keeps working. |
| `-e ADMIN_EMAIL=admin@example.com` | Email for `ADMIN_USER`. Defaults to `<ADMIN_USER>@example.com` for a new user; an existing user's email only changes when this is set. |
| `-e AUTO_REQUIRE_EXTENSIONS=false` | Turn off requiring the extensions mounted in `/data/extensions` on startup, see [Developing an extension](#developing-an-extension). |
| `-e CUSTOM_ENTRYPOINT_COMMAND="..."` | Run these commands on every start. Mounting a script at `/data/custom-entrypoint.sh` does the same. |
| `-e CUSTOM_ENTRYPOINT_ONCE_COMMAND="..."` | Run these commands only on the first start of an environment, before `CUSTOM_ENTRYPOINT_COMMAND`. Mounting `/data/custom-entrypoint-once.sh` does the same. See [Startup hooks](#startup-hooks). |

### Health check

The images have a `HEALTHCHECK` that passes once the startup is done, MySQL answers and the storefront responds. That makes `docker compose up --wait` and `depends_on: condition: service_healthy` work, and in a script you can wait with:

```
timeout 600 bash -c 'until [ "$(docker inspect -f "{{.State.Health.Status}}" magento)" = healthy ]; do sleep 2; done'
```

### Developing an extension

Mount your extension in `/data/extensions/<name>`. On startup the container runs `composer require <name>:@dev` for every mounted `/data/extensions/*/composer.json` that is not required yet, and runs `setup:upgrade` when it added something. Modules you `docker cp` in after starting the container are left alone, so require those yourself as before. Composer symlinks the folder, so changes on your machine are live in the container.

```
docker run -d \
    --name=magento \
    -p 1234:80 \
    -e URL=http://localhost:1234/ \
    -v ./my-module:/data/extensions/my-module \
    -v magento-db:/var/lib/mysql \
    --stop-timeout 30 \
    ghcr.io/controlaltdelete-nl/magento2-in-a-box/magento-project-community-edition:php85-fpm-magento2.4.9
```

The `magento-db` volume keeps the database between containers. `docker stop` shuts MySQL down cleanly; give it 30 seconds (`--stop-timeout 30`, or `stop_grace_period: 30s` in Docker Compose), because MySQL and Elasticsearch can need more than Docker's default of 10.

### Startup hooks

`custom-entrypoint-once.sh` runs before `custom-entrypoint.sh`, and only once per environment: a marker in the MySQL datadir records that it ran. A fresh database volume, or a new container without one, runs it again; restarting the container or starting a new one on the same volume skips it. When it fails the container stops, and the hook runs again on the next start.

### Behind a TLS-terminating proxy

To run behind Traefik, Caddy, the DDEV router or another proxy that terminates TLS, set `URL` to the https address and let the proxy forward plain HTTP to port 80. The proxy has to send `X-Forwarded-Proto: https`, which most do by default.

## Commands

There are a few special command that you can run. 

> Note: you need to have the container started before running any of these commands.

| Info                              | Magento 2 Command                                           | Mage-OS Command                                             |
|-----------------------------------|-------------------------------------------------------------|-------------------------------------------------------------|
| bin/magento                       | `docker exec magento bin/magento <your:command:is:my:wish>` | `docker exec mage-os bin/magento <your:command:is:my:wish>` |
| magerun2                          | `docker exec magento magerun2 <your:command:is:my:wish>`    | `docker exec mage-os magerun2 <your:command:is:my:wish>`    |
| Change the base URL               | `docker exec magento ./change-base-url <domain-name>`       | `docker exec mage-os ./change-base-url <domain-name>`       | 
| Disable two-factor authentication | `docker exec magento ./disable-2fa`                         | `docker exec mage-os ./disable-2fa`                         | 
| Set config values                 | `docker exec magento ./bulk-config-set <path> <value>`      | `docker exec mage-os ./bulk-config-set <path> <value>`      |

`bulk-config-set` runs `bin/magento config:set` for many values while booting Magento only once, which is a lot faster than separate calls. Pass one value per line on stdin, with the same arguments you would give `config:set`. Use `docker exec -i`, otherwise Docker gives the script no stdin:

```
docker exec -i magento ./bulk-config-set <<'EOF'
web/cookie/cookie_lifetime 86400
general/store_information/name "My store"
general/locale/code nl_NL --scope=stores --scope-code=default
EOF
```

Empty lines and lines starting with `#` are skipped. It stops at the first failing line with a non-zero exit code. Write `\\` for a literal backslash.

### GitHub Actions

In the examples folder you can find 2 examples for integration and unit tests. View the [`readme.md`](examples/github) to see how you can start with this in your own project (hint: copy 2 files, add the composer name of your package, and you are good to go).

## Image tags

Every build is published under a fully qualified tag, for example `php85-fpm-magento2.4.9` or `php85-fpm-mage-os3.4.0-sample-data`. On top of that there are two floating tags that always point at the newest tested release on the default PHP version:

| Tag                  | Points at                       |
|----------------------|---------------------------------|
| `latest`             | Newest release, no sample data  |
| `latest-sample-data` | Newest release, with sample data |

```bash
docker pull ghcr.io/controlaltdelete-nl/magento2-in-a-box/magento-project-community-edition:latest
docker pull ghcr.io/controlaltdelete-nl/magento2-in-a-box/mage-os-community-edition:latest
```

Pin a specific tag if you need a reproducible build; `latest` moves when a new Magento or Mage-OS release is added. The `latest` tags are only published to GitHub Container Registry, not to the deprecated Docker Hub images.

### Apple Silicon and ARM runners

These tags are multi-arch (`linux/amd64` and `linux/arm64`), so Docker pulls the native image on Apple Silicon and on ARM CI runners like `ubuntu-24.04-arm`:

- `latest` and `latest-sample-data`
- The newest patch of each supported Magento line on its default PHP version, currently `php85-fpm-magento2.4.9`, `php84-fpm-magento2.4.8-p5` and `php83-fpm-magento2.4.7-p10`, plus their `-sample-data` and `magento<version>` tags
- The newest release of the current and previous Mage-OS major on its default PHP version, currently `php85-fpm-mage-os4.2.0` and `php85-fpm-mage-os3.6.0`, plus their `-sample-data` and `mage-os<version>` tags

All other tags are `linux/amd64` only and run under emulation on ARM. arm64 moves along with new releases: when `2.4.8-p6` comes out, the `2.4.8-p5` tags go back to `linux/amd64` on the next weekly rebuild. On ARM, stay on the newest patch or `latest`. The `-amd64` and `-arm64` suffixed tags are build intermediates; use the tag without suffix.

## Version matrix

View [Mage-OS versions](#mage-os-versions) below.

| Magento version | PHP 8.5 | PHP 8.4 | PHP 8.3 | PHP 8.2 | PHP 8.1 | PHP 7.4 | PHP 7.3 |
|-----------------|---------|---------|---------|---------|---------|---------|---------|
| 2.4.9           | x       | x       | x       | -       | -       | -       | -       |
| 2.4.8-p5        | -       | x       | x       | -       | -       | -       | -       |
| 2.4.8-p4        | -       | x       | x       | -       | -       | -       | -       |
| 2.4.8-p3        | -       | x       | x       | -       | -       | -       | -       |
| 2.4.8-p2        | -       | x       | x       | -       | -       | -       | -       |
| 2.4.8-p1        | -       | x       | x       | -       | -       | -       | -       |
| 2.4.8           | -       | x       | x       | -       | -       | -       | -       |
| 2.4.7-p10       | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p9        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p8        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p7        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p6        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p5        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p4        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p3        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p2        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7-p1        | -       | -       | x       | x       | -       | -       | -       |
| 2.4.7           | -       | -       | x       | x       | -       | -       | -       |
| 2.4.6-p15       | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p14       | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p13       | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p12       | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p11       | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p10       | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p9        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p8        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p7        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p6        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p5        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p4        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p3        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6-p2        | -       | -       | -       | -       | -       | -       | -       |
| 2.4.6-p1        | -       | -       | -       | x       | x       | -       | -       |
| 2.4.6           | -       | -       | -       | x       | x       | -       | -       |
| 2.4.5-p14       | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p13       | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p12       | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p11       | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p10       | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p9        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p8        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p7        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p6        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p5        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p4        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p3        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p2        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5-p1        | -       | -       | -       | -       | x       | -       | -       |
| 2.4.5           | -       | -       | -       | -       | x       | -       | -       |
| 2.4.4-p13       | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p12       | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p11       | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p10       | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p9        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p8        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p7        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p6        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p5        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p4        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p3        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p2        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4-p1        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.4           | -       | -       | -       | -       | -       | x       | -       |
| 2.4.3-p2        | -       | -       | -       | -       | -       | x       | -       |
| 2.4.3-p1        | -       | -       | -       | -       | -       | x       | x       |
| 2.4.3           | -       | -       | -       | -       | -       | x       | x       |
| 2.4.2-p2        | -       | -       | -       | -       | -       | x       | x       |
| 2.4.2-p1        | -       | -       | -       | -       | -       | x       | x       |
| 2.4.2           | -       | -       | -       | -       | -       | x       | x       |
| 2.4.1-p1        | -       | -       | -       | -       | -       | x       | x       |
| 2.4.1           | -       | -       | -       | -       | -       | x       | x       |
| 2.4.0-p1        | -       | -       | -       | -       | -       | x       | x       |
| 2.4.0           | -       | -       | -       | -       | -       | x       | x       |


# Mage-OS Versions
| Mage-OS Version | PHP 8.5 | PHP 8.4 | PHP 8.3 | PHP 8.2 |
|-----------------|---------|---------|---------|---------|
| 4.2.0           | x       | x       | x       | -       |
| 4.1.0           | x       | x       | x       | -       |
| 4.0.0           | x       | x       | x       | -       |
| 3.6.0           | x       | x       | x       | -       |
| 3.5.0           | x       | x       | x       | -       |
| 3.4.0           | x       | x       | x       | -       |
| 3.3.0           | x       | x       | x       | -       |
| 3.2.0           | x       | x       | x       | -       |
| 3.1.0           | x       | x       | x       | -       |
| 3.0.0           | x       | x       | x       | -       |
| 2.3.0           | -       | x       | x       | -       |
| 2.2.2           | -       | x       | x       | -       |
| 2.2.1           | -       | x       | x       | -       |
| 2.2.0           | -       | x       | x       | -       |
| 2.1.0           | -       | x       | x       | -       |
| 2.0.0           | -       | x       | x       | -       |
| 1.3.1           | -       | -       | x       | -       |
| 1.3.0           | -       | -       | x       | -       |
| 1.2.0           | -       | -       | x       | -       |
| 1.1.1           | -       | -       | x       | -       |
| 1.1.0           | -       | -       | x       | -       |
| 1.0.6           | -       | -       | x       | -       |
| 1.0.5           | -       | -       | x       | -       |
| 1.0.4           | -       | -       | x       | -       |
| 1.0.3           | -       | -       | x       | -       |
| 1.0.2           | -       | -       | x       | -       |
| 1.0.1           | -       | -       | -       | x       |
| 1.0.0           | -       | -       | -       | x       |
